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

# One provider cache for every init this gate runs (root, Guard 3 graph copy, F8 fixture), so the
# locked providers are downloaded once. A caller-set TF_PLUGIN_CACHE_DIR is kept.
if [[ -z "${TF_PLUGIN_CACHE_DIR:-}" ]]; then
  TF_PLUGIN_CACHE_DIR="${RUNNER_TF_PLUGIN_CACHE_DIR:-${TMPDIR:-/tmp}/factory-orchestrator-tf-plugin-cache}"
fi
mkdir -p "$TF_PLUGIN_CACHE_DIR"
export TF_PLUGIN_CACHE_DIR

# Whether the tests/tf-1.11 render twin runs on Terraform <version>: prints run, skip or bad (unparseable).
render_twin_verdict() {
  if [[ ! "$1" =~ ^([0-9]+)\.([0-9]+)\.[0-9]+([-+].*)?$ ]]; then
    echo bad
  elif (( BASH_REMATCH[1] > 1 || (BASH_REMATCH[1] == 1 && BASH_REMATCH[2] >= 11) )); then
    echo run
  else
    echo skip
  fi
}
for row in 1.10.5:skip 1.11.0:run 2.0.0:run :bad garbage:bad; do
  got="$(render_twin_verdict "${row%%:*}")"
  if [[ "$got" == "${row#*:}" ]]; then
    ok "render twin verdict for Terraform '${row%%:*}' is $got"
  else
    bad "render twin verdict for Terraform '${row%%:*}' is '$got', want ${row#*:}"
  fi
done

# --- 1. terraform fmt + validate + test --------------------------------------
for tftest in supabase-pin runner-stages; do
  if [[ -f "$INFRA_DIR/tests/$tftest.tftest.hcl" ]]; then
    ok "tests/$tftest.tftest.hcl present"
  else
    bad "tests/$tftest.tftest.hcl missing"
  fi
done

if [[ "$GUARD_ONLY" -eq 0 ]]; then
  if command -v terraform >/dev/null 2>&1; then
    if (unset "${!TF_CLI_ARGS@}" "${!TF_LOG@}"; terraform fmt -check -recursive .) >/dev/null; then
      ok "terraform fmt -check -recursive"
    else
      bad "terraform fmt -check -recursive"
    fi
    if [[ ! -d .terraform ]]; then
      (unset "${!TF_VAR_@}" "${!TF_CLI_ARGS@}" "${!TF_LOG@}" "${!CLOUDFLARE_@}" "${!DOPPLER_@}" "${!AWS_@}"; terraform init -backend=false -input=false) >/dev/null
    fi
    if (unset "${!TF_VAR_@}" "${!TF_CLI_ARGS@}" "${!TF_LOG@}" "${!CLOUDFLARE_@}" "${!DOPPLER_@}" "${!AWS_@}"; terraform validate -no-color) >/dev/null; then
      ok "terraform validate"
    else
      bad "terraform validate"
    fi
    TF_TEST_RC=0
    TF_TEST_OUT="$(
      (
        unset "${!TF_VAR_@}" "${!TF_CLI_ARGS@}" "${!TF_LOG@}" "${!CLOUDFLARE_@}" "${!DOPPLER_@}" "${!AWS_@}"
        terraform test -no-color
      ) 2>&1
    )" || TF_TEST_RC=$?
    if [[ "$TF_TEST_RC" -eq 0 ]] && grep -qE '^Success![[:space:]]+[1-9][0-9]*[[:space:]]+passed,[[:space:]]+0[[:space:]]+failed\.$' <<<"$TF_TEST_OUT"; then
      ok "terraform test -no-color (scrubbed env)"
    else
      bad "terraform test -no-color failed (rc=$TF_TEST_RC)"
      printf '%s\n' "$TF_TEST_OUT" >&2
    fi
    # The render twin needs override_during (Terraform >= 1.11); the CI pin (1.10.5) cannot load it, so it lives in
    # tests/tf-1.11/, which a plain `terraform validate` or `terraform test` does not read, and runs here only on a
    # new enough binary, with a visible skip line otherwise.
    TF_VER="$(terraform version -json 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["terraform_version"])' 2>/dev/null || true)"
    TF_TWIN="$(render_twin_verdict "$TF_VER")"
    if [[ "$TF_TWIN" == run ]]; then
      TF_RENDER_RC=0
      TF_RENDER_OUT="$(
        (
          unset "${!TF_VAR_@}" "${!TF_CLI_ARGS@}" "${!TF_LOG@}" "${!CLOUDFLARE_@}" "${!DOPPLER_@}" "${!AWS_@}"
          terraform test -no-color -test-directory=tests/tf-1.11
        ) 2>&1
      )" || TF_RENDER_RC=$?
      if [[ "$TF_RENDER_RC" -eq 0 ]] && grep -qE '^Success![[:space:]]+2[[:space:]]+passed,[[:space:]]+0[[:space:]]+failed\.$' <<<"$TF_RENDER_OUT"; then
        ok "terraform test -test-directory=tests/tf-1.11 (render twin, Terraform $TF_VER)"
      else
        bad "terraform test -test-directory=tests/tf-1.11 failed (rc=$TF_RENDER_RC)"
        printf '%s\n' "$TF_RENDER_OUT" >&2
      fi
    elif [[ "$TF_TWIN" == skip ]]; then
      printf 'note runner: render twin tests/tf-1.11 not run (Terraform %s < 1.11)\n' "$TF_VER"
    else
      bad "render twin tests/tf-1.11 not run: unparseable Terraform version '$TF_VER'"
    fi
  else
    bad "terraform not installed: fmt/validate/test not run"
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

# --- 3. Closed-set HCL guard scanner + single-process mutation suite ---------
PY_OUT="$(python3 -I - "$INFRA_DIR" <<'PY'
import pathlib
import re
import sys

infra_root = pathlib.Path(sys.argv[1]).resolve()

SOLEUR_ACCOUNT_ID = "66d4f93f7397f196544e9fe84c3557c2"
SOLEUR_ZONE_ID = "951ce525552201ec6c696b24251abed7"
KEYWARD_ACCOUNT_ID = "ef4cdddb9aae42cb" "52055c99a4e8b912"
LEGACY_ACCOUNT_ID = "4d5ba6f096b2686f" "bdd404167dd4e125"
PROD_WEB_SUPABASE_REF = "ifsccnjhym" "dmidffkzhl"
PROD_INNGEST_SUPABASE_REF = "pigsfuxrui" "opinouvjwy"

BLOCK_KINDS = {"terraform", "provider", "variable", "output", "locals", "resource", "data"}
PROVIDERS = {"cloudflare", "doppler", "random", "hcloud"}
PROVIDER_ATTRS = {
    "cloudflare": {"api_token", "retries", "min_backoff", "max_backoff", "alias"},
    "doppler": {"doppler_token"},
    "random": set(),
    "hcloud": {"token"},
}
PROVIDER_PINNED_ATTRS = {
    "cloudflare": {"api_token": "var.cf_factory_api_token"},
    "doppler": {"doppler_token": "var.doppler_token_tf"},
    # ADR-352 CTO ruling F8: a null or "" token gets a 64-zero placeholder (measured: the 1.63.0
    # provider refuses a null or non-64-character token at configure time).
    "hcloud": {"token": 'coalesce(var.hcloud_token_factory, format("%064d", 0))'},
}
# ADR-352 CTO ruling F7: exactly one aliased cloudflare provider, `dns`, on the Zone.DNS:Edit token,
# with the same retry trio as the default provider. Its single consumer is pinned in runner-closed-sets.sh.
PROVIDER_ALIAS_PINNED = {
    ("cloudflare", "dns"): {
        "api_token": "var.cf_api_token_dns_edit",
        "retries": "6",
        "min_backoff": "15",
        "max_backoff": "120",
    },
}
PROVIDER_CONFIGS_EXPECTED = {("cloudflare", None), ("cloudflare", "dns"), ("doppler", None), ("hcloud", None)}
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
    "factory_supabase_url",
    "factory_supabase_service_role_key",
}
SENSITIVE_REQUIRED_VARS = {
    "cf_factory_api_token",
    "doppler_token_tf",
    "factory_supabase_service_role_key",
}
SENSITIVE_PLAIN_TEXT_IDENTS = SENSITIVE_REQUIRED_VARS | {
    "random_password",
    "client_secret",
    "client_id",
    "doppler_secret",
    "cloudflare_zero_trust_access_service_token",
}
FORBIDDEN_DOPPLER_EXFIL_IDENTS = {
    "doppler_token_tf",
    "cf_factory_api_token",
}
ORCH_ALLOWED_BINDING_TYPES = {
    "durable_object_namespace",
    "workflow",
    "r2_bucket",
    "queue",
    "plain_text",
    "secret_text",
}
ORCH_BINDINGS_PINNED = {
    "MAIN_GUARD_DO": ("durable_object_namespace", {"type", "name", "class_name"}, {"class_name": '"MainGuardDOEntrypoint"'}),
    "CALLBACK_INBOX_DO": ("durable_object_namespace", {"type", "name", "class_name"}, {"class_name": '"CallbackInboxDOEntrypoint"'}),
    "FACTORY_WORKFLOW": ("workflow", {"type", "name", "workflow_name", "class_name"}, {"workflow_name": "local.workflow_name", "class_name": '"FactoryRunWorkflowEntrypoint"'}),
    "RUNNER_PURGE_WORKFLOW": ("workflow", {"type", "name", "workflow_name", "class_name"}, {"workflow_name": "local.runner_purge_workflow_name", "class_name": '"RunnerPurgeWorkflowEntrypoint"'}),
    "ARTIFACT_BUCKET": ("r2_bucket", {"type", "name", "bucket_name", "jurisdiction"}, {"bucket_name": "cloudflare_r2_bucket.factory_artifact_store_eu.name", "jurisdiction": '"eu"'}),
    "COMPOUNDING_QUEUE": ("queue", {"type", "name", "queue_name"}, {"queue_name": "cloudflare_queue.factory_compounding_eu.queue_name"}),
    "WORKER_ORIGIN": ("plain_text", {"type", "name", "text"}, {"text": "var.worker_origin"}),
    "FACTORY_STAGING_DISPATCH_URL": ("plain_text", {"type", "name", "text"}, {"text": "local.dispatch_url"}),
    "CALLBACK_HMAC_SECRET": ("secret_text", {"type", "name", "text"}, {"text": "random_password.callback_hmac_secret.result"}),
    "FACTORY_DISPATCH_HMAC_SECRET": ("secret_text", {"type", "name", "text"}, {"text": "random_password.dispatch_hmac_secret.result"}),
    "MAIN_GUARD_INTERNAL_SECRET": ("secret_text", {"type", "name", "text"}, {"text": "random_password.main_guard_internal_secret.result"}),
    "REPAIR_ATTESTATION_SECRET": ("secret_text", {"type", "name", "text"}, {"text": "random_password.repair_attestation_secret.result"}),
    "PRIVACY_HMAC_SECRET": ("secret_text", {"type", "name", "text"}, {"text": "random_password.privacy_hmac_secret.result"}),
    "FACTORY_STAGING_ACCESS_CLIENT_ID": ("secret_text", {"type", "name", "text"}, {"text": "cloudflare_zero_trust_access_service_token.factory_staging_dispatch.client_id"}),
    "FACTORY_STAGING_ACCESS_CLIENT_SECRET": ("secret_text", {"type", "name", "text"}, {"text": "cloudflare_zero_trust_access_service_token.factory_staging_dispatch.client_secret"}),
    "FACTORY_SUPABASE_URL": ("plain_text", {"type", "name", "text"}, {"text": "var.factory_supabase_url"}),
    "FACTORY_SUPABASE_SERVICE_ROLE_KEY": ("secret_text", {"type", "name", "text"}, {"text": "var.factory_supabase_service_role_key"}),
}
DOPPLER_SECRETS_PINNED = {
    "cf_account_id": ('"CF_ACCOUNT_ID"', "local.cf_account_id"),
    "worker_origin": ('"WORKER_ORIGIN"', "var.worker_origin"),
    "staging_dispatch_url": ('"FACTORY_STAGING_DISPATCH_URL"', "local.dispatch_url"),
    "staging_access_client_id": ('"FACTORY_STAGING_ACCESS_CLIENT_ID"', "cloudflare_zero_trust_access_service_token.factory_staging_dispatch.client_id"),
    "staging_access_client_secret": ('"FACTORY_STAGING_ACCESS_CLIENT_SECRET"', "cloudflare_zero_trust_access_service_token.factory_staging_dispatch.client_secret"),
    "callback_hmac_secret": ('"CALLBACK_HMAC_SECRET"', "random_password.callback_hmac_secret.result"),
    "dispatch_hmac_secret": ('"FACTORY_DISPATCH_HMAC_SECRET"', "random_password.dispatch_hmac_secret.result"),
    "main_guard_internal_secret": ('"MAIN_GUARD_INTERNAL_SECRET"', "random_password.main_guard_internal_secret.result"),
    "repair_attestation_secret": ('"REPAIR_ATTESTATION_SECRET"', "random_password.repair_attestation_secret.result"),
    "privacy_hmac_secret": ('"PRIVACY_HMAC_SECRET"', "random_password.privacy_hmac_secret.result"),
    "factory_supabase_url": ('"FACTORY_SUPABASE_URL"', "var.factory_supabase_url"),
    "factory_supabase_service_role_key": ('"FACTORY_SUPABASE_SERVICE_ROLE_KEY"', "var.factory_supabase_service_role_key"),
}
QUEUE_NAMES_PINNED = {
    "factory_compounding_eu": '"soleur-factory-compounding-staging-eu"',
    "factory_compounding_dlq_eu": '"soleur-factory-compounding-dlq-staging-eu"',
}
COMPAT_DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
OUTPUTS_PINNED = {
    "account_id": "local.cf_account_id",
    "worker_script_name": "cloudflare_workers_script.factory_orchestrator.script_name",
    "dispatch_sink_script_name": "cloudflare_workers_script.factory_dispatch_sink.script_name",
    "dispatch_custom_domain_hostname": "cloudflare_workers_custom_domain.factory_dispatch_sink.hostname",
    "workflow_name": "cloudflare_workflow.factory_run.workflow_name",
    "r2_bucket_name": "cloudflare_r2_bucket.factory_artifact_store_eu.name",
    "compounding_queue_name": "cloudflare_queue.factory_compounding_eu.queue_name",
    "compounding_dlq_name": "cloudflare_queue.factory_compounding_dlq_eu.queue_name",
    "access_application_domain": "cloudflare_zero_trust_access_application.factory_staging_dispatch.domain",
    "doppler_config": "doppler_config.factory_staging.name",
    "runner_tunnel_id": "one(cloudflare_zero_trust_tunnel_cloudflared.factory_runner[*].id)",
    "runner_access_aud": "one(cloudflare_zero_trust_access_application.factory_runner[*].aud)",
    "runner_server_id": "one(hcloud_server.factory_runner[*].id)",
}
LOCALS_PINNED = {
    "cf_account_id": f'"{SOLEUR_ACCOUNT_ID}"',
    "soleur_zone_id": f'"{SOLEUR_ZONE_ID}"',
    "environment": '"staging"',
    "script_name": '"soleur-factory-orchestrator-staging"',
    "dispatch_sink_script_name": '"soleur-factory-dispatch-sink-staging"',
    "workflow_name": '"soleur-factory-run-staging"',
    "runner_purge_workflow_name": '"soleur-factory-runner-purge-staging"',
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
    "deploy-web-1.soleur.ai",
    "deploy-web-2.soleur.ai",
    "deploy-bridge.soleur.ai",
    "WEBHOOK" "_DEPLOY_SECRET",
    "CF_ACCESS" "_CLIENT_ID",
    "CF_ACCESS" "_CLIENT_SECRET",
    KEYWARD_ACCOUNT_ID,
    LEGACY_ACCOUNT_ID,
    PROD_WEB_SUPABASE_REF,
    PROD_INNGEST_SUPABASE_REF,
    "api.soleur.ai",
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
    "erased-tenants-30d": ("v1/erased-tenants/", 2592000),
    "forensic-transcripts-30d": ("v1/forensic-transcripts/", 2592000),
    "stage-manifests-90d": ("v1/stage-manifests/", 7776000),
    "structured-evidence-90d": ("v1/structured-evidence/", 7776000),
}

SINK_SCRIPT_ATTRS = {
    "account_id",
    "script_name",
    "main_module",
    "content_file",
    "content_sha256",
    "content_type",
    "compatibility_date",
    "bindings",
    "observability",
}
ORCH_SCRIPT_ATTRS = SINK_SCRIPT_ATTRS | {"compatibility_flags", "migrations"}
ORCH_COMPAT_FLAGS_PINNED = ["fetch_redirect_error"]
SINK_SUBDOMAIN_ATTRS = {"account_id", "script_name", "enabled", "previews_enabled"}
CUSTOM_DOMAIN_ATTRS = {
    "account_id",
    "zone_id",
    "hostname",
    "service",
    "enabled",
    "previews_enabled",
    "depends_on",
}
SINK_BINDINGS_PINNED = {
    ("plain_text", "DISPATCH_ORIGIN"): '"https://${local.dispatch_hostname}"',
    ("plain_text", "ACCESS_AUD"): "cloudflare_zero_trust_access_application.factory_staging_dispatch.aud",
    ("secret_text", "FACTORY_DISPATCH_HMAC_SECRET"): "random_password.dispatch_hmac_secret.result",
}


class Bad(Exception):
    pass


class NonLiteral(Exception):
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
        if c == "#" or t.startswith("//", j):
            k = t.find("\n", j)
            j = len(t) if k < 0 else k + 1
            continue
        if t.startswith("/*", j):
            k = t.find("*/", j + 2)
            if k < 0:
                raise Bad("unterminated /* comment in interpolation")
            j = k + 2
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
            nxt = t[j + 1 : j + 2]
            if nxt in ESC:
                buf.append(ESC[nxt])
                j += 2
            elif nxt == "u" and len(t) >= j + 6 and all(ch in "0123456789abcdefABCDEF" for ch in t[j + 2 : j + 6]):
                buf.append(chr(int(t[j + 2 : j + 6], 16)))
                j += 6
            elif nxt == "U" and len(t) >= j + 10 and all(ch in "0123456789abcdefABCDEF" for ch in t[j + 2 : j + 10]):
                cp = int(t[j + 2 : j + 10], 16)
                if cp > 0x10FFFF:
                    raise Bad("invalid unicode code point")
                buf.append(chr(cp))
                j += 10
            else:
                raise Bad(f"unsupported string escape \\{nxt}")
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


def expr_idents(expr):
    """Yield every identifier referenced directly or inside interpolated strings/heredocs."""
    for tok in expr:
        if tok[0] == "IDENT":
            yield tok[1]
        elif tok[0] == "STR" and tok[2]:
            for m in IDENT.finditer(tok[1]):
                yield m.group(0)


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
    seen_attrs = set()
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
            if val in seen_attrs:
                raise Bad(f"duplicate attribute {val}")
            seen_attrs.add(val)
            expr, depth = [], 0
            while pos < len(toks):
                k = toks[pos]
                if depth == 0 and (k[0] == "NL" or k[:2] == ("P", "}")):
                    break
                if k[0] == "P" and k[1] in "([{":
                    depth += 1
                elif k[0] == "P" and k[1] in ")]}":
                    depth -= 1
                    if depth < 0:
                        raise Bad("unbalanced closing delimiter")
                expr.append(k)
                pos += 1
            if depth != 0:
                raise Bad("unterminated expression")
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


def literal(expr):
    toks = [k for k in expr if k[0] != "NL"]
    val, pos = lit_value(toks, 0)
    if pos != len(toks):
        raise NonLiteral()
    return val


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
    if lcs[0]["labels"] or blocks(lcs[0]["body"]):
        return False
    la = attrs(lcs[0]["body"])
    if set(la.keys()) != {"prevent_destroy"}:
        return False
    try:
        return literal(la["prevent_destroy"]) is True
    except NonLiteral:
        return False


def parse_object_list(expr):
    """Parse HCL `[ { k = expr, ... }, ... ]` preserving NL boundaries."""
    pos, n = 0, len(expr)
    while pos < n and expr[pos][0] == "NL":
        pos += 1
    if pos >= n or expr[pos][:2] != ("P", "["):
        raise Bad("expected '['")
    pos += 1
    items = []
    expect_comma_or_end = False
    while True:
        while pos < n and expr[pos][0] == "NL":
            pos += 1
        if pos >= n:
            raise Bad("unterminated '['")
        if expr[pos][:2] == ("P", "]"):
            pos += 1
            while pos < n and expr[pos][0] == "NL":
                pos += 1
            if pos != n:
                raise Bad("trailing tokens after ']'")
            return items
        if expect_comma_or_end:
            if expr[pos][:2] != ("P", ","):
                raise Bad("expected ',' between list objects")
            pos += 1
            expect_comma_or_end = False
            continue
        if expr[pos][:2] != ("P", "{"):
            raise Bad("expected '{' inside object list")
        pos += 1
        obj = {}
        while True:
            while pos < n and (expr[pos][0] == "NL" or expr[pos][:2] == ("P", ",")):
                pos += 1
            if pos >= n:
                raise Bad("unterminated '{'")
            if expr[pos][:2] == ("P", "}"):
                pos += 1
                break
            k = expr[pos]
            if k[0] not in ("IDENT", "STR") or k[2]:
                raise Bad("object key must be static identifier/string")
            pos += 1
            while pos < n and expr[pos][0] == "NL":
                pos += 1
            if pos >= n or expr[pos][:2] not in (("P", "="), ("P", ":")):
                raise Bad("object attribute missing '=' or ':'")
            pos += 1
            val_toks = []
            depth = 0
            while pos < n:
                cur = expr[pos]
                if depth == 0 and (cur[0] == "NL" or cur[:2] in (("P", ","), ("P", "}"))):
                    break
                if cur[0] == "P" and cur[1] in "([{":
                    depth += 1
                elif cur[0] == "P" and cur[1] in ")]}":
                    depth -= 1
                    if depth < 0:
                        raise Bad("unbalanced closing delimiter in object attribute")
                val_toks.append(cur)
                pos += 1
            if not norm(val_toks):
                raise Bad(f"empty value for key {k[1]}")
            if k[1] in obj:
                raise Bad(f"duplicate object key {k[1]}")
            obj[k[1]] = val_toks
        items.append(obj)
        expect_comma_or_end = True


def parse_depends_on_refs(expr):
    """Parse HCL `depends_on = [ addr1, addr2 ]` with strict IDENT ('.' IDENT)+ alternation."""
    pos, n = 0, len(expr)
    while pos < n and expr[pos][0] == "NL":
        pos += 1
    if pos >= n or expr[pos][:2] != ("P", "["):
        return None
    pos += 1
    refs = set()
    cur = []
    expect_item = True
    while pos < n:
        tok = expr[pos]
        pos += 1
        if tok[0] == "NL":
            if cur:
                # Line break inside a single dotted reference is disallowed
                while pos < n and expr[pos][0] == "NL":
                    pos += 1
                if pos < n and expr[pos][:2] not in (("P", ","), ("P", "]")):
                    return None
            continue
        if tok[:2] == ("P", "]"):
            if cur:
                if len(cur) < 3 or len(cur) % 2 == 0:
                    return None
                for idx, part in enumerate(cur):
                    if idx % 2 == 0 and part[0] != "IDENT":
                        return None
                    if idx % 2 == 1 and part[:2] != ("P", "."):
                        return None
                refs.add("".join(p[1] for p in cur))
            while pos < n and expr[pos][0] == "NL":
                pos += 1
            return refs if pos == n else None
        if tok[:2] == ("P", ","):
            if not cur:
                return None
            if len(cur) < 3 or len(cur) % 2 == 0:
                return None
            for idx, part in enumerate(cur):
                if idx % 2 == 0 and part[0] != "IDENT":
                    return None
                if idx % 2 == 1 and part[:2] != ("P", "."):
                    return None
            refs.add("".join(p[1] for p in cur))
            cur = []
            expect_item = False
            continue
        if tok[0] == "IDENT" or tok[:2] == ("P", "."):
            cur.append(tok)
            expect_item = True
        else:
            return None
    return None


def scan_files(tf_map, extra_filenames=()):
    out = []
    for fname in extra_filenames:
        # runner.auto.tfvars at the root is the one committed tfvars file (ADR-352 F11, F24); its
        # closed eight-name set is checked by tests/runner-closed-sets.sh.
        if fname == "runner.auto.tfvars":
            continue
        if fname.endswith((".tf.json", ".tofu", ".tofu.json", ".tfvars", ".tfvars.json")):
            out.append(f"{fname}: JSON/OpenTofu/tfvars config is disallowed in this root")
    if not tf_map:
        out.append("floor: scanned 0 .tf files")
        return out

    local_defs = {}
    provider_configs = []
    backends = []
    resources = []
    outputs_seen = {}
    seen_variables = set()

    pinned_variables = {
        "factory_supabase_url": (
            {"description", "type", "nullable"},
            {
                tuple(norm(lex(r'can(regex("^https://[a-z0-9]{20}\\.supabase\\.co$", var.factory_supabase_url))'))),
                tuple(norm(lex(r'var.factory_supabase_url == "https://mlwiodleouzwniehynfz.supabase.co"'))),
            },
            "validation conditions must match pinned canonical regex + soleur-dev pin",
        ),
        "factory_supabase_service_role_key": (
            {"description", "type", "sensitive", "nullable"},
            {
                tuple(
                    norm(
                        lex(
                            r'length(var.factory_supabase_service_role_key) >= 32 '
                            r'&& can(regex("^[!-~]+$", var.factory_supabase_service_role_key))'
                        )
                    )
                )
            },
            "validation condition must match pinned length>=32 printable ASCII rule",
        ),
    }
    worker_origin_validation = {
        tuple(norm(lex(r'can(regex("^https://[a-z0-9-]+\\.soleur\\.workers\\.dev$", var.worker_origin))')))
    }

    for rel in sorted(tf_map.keys()):
        text = tf_map[rel]
        try:
            toks = lex(text)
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
            elif kind == "variable":
                if len(labels) != 1 or name not in VARIABLES:
                    out.append(f'{rel}: variable "{name}" not in allowlist')
                    continue
                if name in seen_variables:
                    out.append(f'{rel}: duplicate variable "{name}"')
                    continue
                seen_variables.add(name)
                vat = attrs(b["body"])
                vblocks = []
                for nb in blocks(b["body"]):
                    if nb["block"] != "validation":
                        out.append(f'{rel}: variable "{name}": nested block {nb["block"]} disallowed')
                        continue
                    if nb["labels"]:
                        out.append(f'{rel}: variable "{name}": validation block must have no labels')
                        continue
                    if blocks(nb["body"]):
                        out.append(f'{rel}: variable "{name}": nested block inside validation disallowed')
                        continue
                    vba = attrs(nb["body"])
                    if set(vba.keys()) != {"condition", "error_message"}:
                        out.append(f'{rel}: variable "{name}": validation must declare exact condition and error_message')
                        continue
                    try:
                        emsg = literal(vba["error_message"])
                    except NonLiteral:
                        emsg = None
                    if not isinstance(emsg, str) or not emsg.strip():
                        out.append(f'{rel}: variable "{name}": validation error_message must be a non-empty literal string')
                        continue
                    vblocks.append(nb)
                if not pinned(vat.get("type", []), "string"):
                    out.append(f'{rel}: variable "{name}" must declare type = string')
                if name in SENSITIVE_REQUIRED_VARS:
                    if not pinned(vat.get("sensitive", []), "true"):
                        out.append(f'{rel}: variable "{name}" must declare sensitive = true')
                    if "default" in vat:
                        out.append(f'{rel}: variable "{name}": default disallowed on sensitive credential variable')
                    if "nullable" in vat and not pinned(vat["nullable"], "false"):
                        out.append(f'{rel}: variable "{name}" must declare nullable = false')
                if name in pinned_variables:
                    allowed_va, want_conds, cond_msg = pinned_variables[name]
                    extra_va = sorted(set(vat.keys()) - allowed_va)
                    if extra_va:
                        out.append(f'{rel}: variable "{name}": disallowed attribute(s) {extra_va}')
                    if not pinned(vat.get("nullable", []), "false"):
                        out.append(f'{rel}: variable "{name}" must declare nullable = false')
                    conds = {tuple(norm(attrs(vb["body"]).get("condition", []))) for vb in vblocks}
                    if len(vblocks) != len(want_conds) or conds != want_conds:
                        out.append(f'{rel}: variable "{name}" {cond_msg}')
                elif name == "worker_origin":
                    extra_va = sorted(set(vat.keys()) - {"description", "type", "default", "nullable"})
                    if extra_va:
                        out.append(f'{rel}: variable "{name}": disallowed attribute(s) {extra_va}')
                    if not pinned(vat.get("default", []), '"https://soleur-factory-orchestrator-staging.soleur.workers.dev"'):
                        out.append(f'{rel}: variable "{name}" default must be pinned to staging workers.dev origin')
                    conds = {tuple(norm(attrs(vb["body"]).get("condition", []))) for vb in vblocks}
                    if len(vblocks) != 1 or conds != worker_origin_validation:
                        out.append(f'{rel}: variable "{name}" validation condition must match pinned staging workers.dev regex')
            elif kind == "output":
                if name not in OUTPUTS_PINNED:
                    out.append(f'{rel}: output "{name}" not in closed allowlist')
                if SECRET_OUTPUT_RE.search(name):
                    out.append(f'{rel}: output "{name}" looks secret-bearing')
                for nb in blocks(b["body"]):
                    out.append(f'{rel}: output "{name}": nested block {nb["block"]} disallowed')
                oat = attrs(b["body"])
                if name in OUTPUTS_PINNED and not pinned(oat.get("value", []), OUTPUTS_PINNED[name]):
                    out.append(f'{rel}: output "{name}" value must be pinned to {OUTPUTS_PINNED[name]}')
                outputs_seen[name] = rel
                for i in b["body"]:
                    for ident in expr_idents(i.get("expr", [])):
                        if ident in ("random_password", "client_secret", "api_token", "var"):
                            out.append(f'{rel}: output "{name}" references secret/var resource/attr {ident}')
            elif kind == "locals":
                for i in b["body"]:
                    if "block" in i:
                        out.append(f"{rel}: locals nested block {i['block']} disallowed")
                        continue
                    local_defs.setdefault(i["attr"], []).append((rel, i["expr"]))
            elif kind == "provider":
                if name not in PROVIDERS:
                    out.append(f'{rel}: provider "{name}" disallowed')
                pat = attrs(b["body"])
                for i in b["body"]:
                    a = i.get("attr") or i.get("block")
                    if "block" in i or a not in PROVIDER_ATTRS.get(name, set()):
                        out.append(f'{rel}: provider "{name}": {a} disallowed (allowlist: {sorted(PROVIDER_ATTRS.get(name, set()))})')
                alias = None
                if "alias" in pat:
                    try:
                        alias = literal(pat["alias"])
                    except NonLiteral:
                        alias = "<non-literal>"
                provider_configs.append((name, alias))
                if alias is None:
                    for pa, want_pa in PROVIDER_PINNED_ATTRS.get(name, {}).items():
                        if not pinned(pat.get(pa, []), want_pa):
                            out.append(f'{rel}: provider "{name}": {pa} must be pinned to {want_pa}')
                else:
                    want_alias = PROVIDER_ALIAS_PINNED.get((name, alias))
                    if want_alias is None:
                        out.append(f'{rel}: provider "{name}" alias {alias!r} not in closed set')
                    else:
                        if set(pat.keys()) != set(want_alias) | {"alias"}:
                            out.append(f'{rel}: provider "{name}" alias {alias!r} attributes mismatch (got {sorted(pat.keys())})')
                        for pa, want_pa in want_alias.items():
                            if not pinned(pat.get(pa, []), want_pa):
                                out.append(f'{rel}: provider "{name}" alias {alias!r}: {pa} must be pinned to {want_pa}')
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

    # 0. Provider configurations (closed set, one block each)
    if sorted(provider_configs, key=str) != sorted(PROVIDER_CONFIGS_EXPECTED, key=str):
        out.append(f"provider configurations mismatch: got {sorted(provider_configs, key=str)}, expected {sorted(PROVIDER_CONFIGS_EXPECTED, key=str)}")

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

    # 3. Resource-level invariants
    seen_scripts = set()
    seen_subdomains = set()
    seen_custom_domains = 0
    seen_buckets = 0
    seen_lifecycles = 0
    seen_queues = 0
    seen_workflows = 0
    seen_access_apps = 0
    seen_access_policies = 0
    seen_doppler_configs = 0
    seen_privacy_random_passwords = 0
    seen_pinned_doppler = {k: 0 for k in DOPPLER_SECRETS_PINNED}
    seen_doppler_secret_names = set()

    for rel, rtype, name, body in resources:
        at = attrs(body)
        where = f"{rel}: {rtype}.{name}"
        if "count" in at or "for_each" in at:
            out.append(f"{where}: count/for_each disallowed on security-pinned staging resources")
        if rtype.startswith("cloudflare_"):
            if "account_id" not in at or not pinned(at["account_id"], "local.cf_account_id"):
                out.append(f"{where}: account_id must be pinned to local.cf_account_id")
        if rtype == "cloudflare_r2_bucket":
            seen_buckets += 1
            if not pinned(at.get("name", []), '"soleur-factory-artifacts-staging-eu"'):
                out.append(f'{where}: name must be "soleur-factory-artifacts-staging-eu"')
            if not pinned(at.get("jurisdiction", []), '"eu"'):
                out.append(f'{where}: jurisdiction must be "eu"')
            if not has_prevent_destroy(body):
                out.append(f"{where}: lifecycle {{ prevent_destroy = true }} is required")
        elif rtype == "cloudflare_r2_bucket_lifecycle":
            seen_lifecycles += 1
            if not pinned(at.get("jurisdiction", []), '"eu"'):
                out.append(f'{where}: jurisdiction must be "eu"')
            if not pinned(at.get("bucket_name", []), "cloudflare_r2_bucket.factory_artifact_store_eu.name"):
                out.append(f"{where}: bucket_name must reference cloudflare_r2_bucket.factory_artifact_store_eu.name")
            if blocks(body, "lifecycle"):
                out.append(f"{where}: lifecycle meta-block (e.g. ignore_changes) disallowed on R2 lifecycle resource")
            try:
                rules = literal(at.get("rules", []))
            except NonLiteral:
                rules = None
                out.append(f"{where}: rules must be literal")
            if not isinstance(rules, list):
                if rules is not None or "rules" in at:
                    out.append(f"{where}: rules must be a literal list")
            else:
                found = {}
                rule_ids = []
                for r in rules:
                    if not isinstance(r, dict) or r.get("enabled") is not True:
                        out.append(f"{where}: every lifecycle rule must be enabled = true")
                        continue
                    rid = r.get("id")
                    if not isinstance(rid, str) or not rid:
                        out.append(f"{where}: every lifecycle rule must have a non-empty string id")
                        continue
                    rule_ids.append(rid)
                    prefix = (r.get("conditions") or {}).get("prefix")
                    cond = (r.get("delete_objects_transition") or {}).get("condition") or {}
                    if cond.get("type") != "Age":
                        out.append(f"{where}: lifecycle rule for {prefix!r} must have condition.type == 'Age'")
                    age = cond.get("max_age")
                    if rid in found:
                        out.append(f"{where}: duplicate lifecycle rule id {rid!r}")
                    found[rid] = (prefix, age)
                if found != EXPECTED_LIFECYCLE_RULES:
                    out.append(f"{where}: lifecycle rule mismatch: expected {EXPECTED_LIFECYCLE_RULES}, got {found}")
                if len(set(rule_ids)) != len(rule_ids):
                    out.append(f"{where}: duplicate lifecycle rule ids: {rule_ids}")
                if rule_ids != sorted(rule_ids):
                    out.append(f"{where}: lifecycle rules must be sorted alphabetically by id (got {rule_ids}, expected {sorted(rule_ids)})")
        elif rtype == "cloudflare_queue":
            seen_queues += 1
            want_q = QUEUE_NAMES_PINNED.get(name)
            if want_q is None:
                out.append(f"{where}: cloudflare_queue name {name!r} not in closed set")
            elif not pinned(at.get("queue_name", []), want_q):
                out.append(f"{where}: queue_name must be {want_q}")
            if not pinned(at.get("jurisdiction", []), '"eu"'):
                out.append(f'{where}: jurisdiction must be "eu"')
        elif rtype == "cloudflare_workflow":
            seen_workflows += 1
            want_wf = {
                "factory_run": ("local.workflow_name", '"FactoryRunWorkflowEntrypoint"'),
                "runner_purge": ("local.runner_purge_workflow_name", '"RunnerPurgeWorkflowEntrypoint"'),
            }.get(name)
            if want_wf is None:
                out.append(f"{where}: cloudflare_workflow name {name!r} not in closed set")
            else:
                if not pinned(at.get("workflow_name", []), want_wf[0]):
                    out.append(f"{where}: workflow_name must be {want_wf[0]}")
                if not pinned(at.get("class_name", []), want_wf[1]):
                    out.append(f"{where}: class_name must be {want_wf[1]}")
                if not pinned(at.get("script_name", []), "cloudflare_workers_script.factory_orchestrator.script_name"):
                    out.append(f"{where}: script_name must reference cloudflare_workers_script.factory_orchestrator.script_name")
            if not pinned(at.get("jurisdiction", []), '"eu"'):
                out.append(f'{where}: jurisdiction must be "eu"')
        elif rtype == "cloudflare_workers_script":
            if name in seen_scripts:
                out.append(f"{where}: duplicate cloudflare_workers_script name {name}")
            seen_scripts.add(name)
            for forbidden_attr in ("logpush", "tail_consumers", "keep_bindings"):
                if forbidden_attr in at:
                    out.append(f"{where}: disallowed attribute {forbidden_attr}")
            try:
                cdate = literal(at.get("compatibility_date", []))
            except NonLiteral:
                cdate = None
            if not isinstance(cdate, str) or not COMPAT_DATE_RE.match(cdate):
                out.append(f"{where}: compatibility_date must be a literal YYYY-MM-DD date")
            try:
                obs = literal(at.get("observability", []))
            except NonLiteral:
                obs = None
                out.append(f"{where}: observability must be literal")
            if not isinstance(obs, dict) or (obs.get("logs") or {}).get("invocation_logs") is not False:
                out.append(f"{where}: observability.logs.invocation_logs must be false")

            if name == "factory_orchestrator":
                extra_attrs = sorted(set(at.keys()) - ORCH_SCRIPT_ATTRS)
                if extra_attrs:
                    out.append(f"{where}: disallowed attribute(s) {extra_attrs}")
                try:
                    cflags = literal(at.get("compatibility_flags", []))
                except NonLiteral:
                    cflags = None
                if cflags != ORCH_COMPAT_FLAGS_PINNED:
                    out.append(f"{where}: compatibility_flags must be literal {ORCH_COMPAT_FLAGS_PINNED!r}")
                if not pinned(at.get("script_name", []), "local.script_name"):
                    out.append(f"{where}: script_name must be local.script_name")
                if not pinned(at.get("main_module", []), '"index.js"'):
                    out.append(f'{where}: main_module must be "index.js"')
                if not pinned(at.get("content_file", []), "local.worker_dist_file"):
                    out.append(f"{where}: content_file must be local.worker_dist_file")
                if not pinned(at.get("content_sha256", []), "filesha256(local.worker_dist_file)"):
                    out.append(f"{where}: content_sha256 must be filesha256(local.worker_dist_file)")
                try:
                    orch_bindings = parse_object_list(at.get("bindings", []))
                except Bad as e:
                    orch_bindings = None
                    out.append(f"{where}: bindings parse error ({e})")
                if orch_bindings is not None:
                    r2_eu_ok = False
                    seen_binding_names = set()
                    pinned_binding_counts = {k: 0 for k in ORCH_BINDINGS_PINNED}
                    for obj in orch_bindings:
                        try:
                            btype = literal(obj.get("type", []))
                            bname = literal(obj.get("name", []))
                            bjur = literal(obj.get("jurisdiction", [])) if "jurisdiction" in obj else None
                        except NonLiteral:
                            out.append(f"{where}: binding type/name/jurisdiction must be literal strings")
                            continue
                        if not isinstance(btype, str) or not isinstance(bname, str):
                            out.append(f"{where}: binding type/name must be literal strings")
                            continue
                        if btype not in ORCH_ALLOWED_BINDING_TYPES:
                            out.append(f'{where}: disallowed binding type "{btype}" on {bname}')
                        if bname in seen_binding_names:
                            out.append(f"{where}: duplicate binding name {bname}")
                        seen_binding_names.add(bname)
                        for val_toks in obj.values():
                            for ident in expr_idents(val_toks):
                                if ident in FORBIDDEN_DOPPLER_EXFIL_IDENTS:
                                    out.append(f"{where}: binding {bname} must not reference provider token {ident}")
                                if btype != "secret_text" and ident in SENSITIVE_PLAIN_TEXT_IDENTS:
                                    out.append(
                                        f'{where}: {btype} binding {bname} must not reference sensitive identifier {ident}'
                                    )
                        if btype == "r2_bucket" and bname == "ARTIFACT_BUCKET" and bjur == "eu":
                            r2_eu_ok = True
                        if bname in ORCH_BINDINGS_PINNED:
                            pinned_binding_counts[bname] += 1
                            want_type, want_keys, want_attrs = ORCH_BINDINGS_PINNED[bname]
                            if set(obj.keys()) != want_keys:
                                out.append(
                                    f"{where}: {bname} binding keys must be exactly {sorted(want_keys)} (got {sorted(obj.keys())})"
                                )
                            if btype != want_type:
                                out.append(f'{where}: {bname} binding must be type "{want_type}"')
                            else:
                                for ak, av in want_attrs.items():
                                    if not pinned(obj.get(ak, []), av):
                                        out.append(f"{where}: {bname} binding must reference {av}")
                        else:
                            out.append(f"{where}: unauthorized orchestrator binding {bname!r}")
                    if not r2_eu_ok:
                        out.append(f'{where}: ARTIFACT_BUCKET r2_bucket binding must pin jurisdiction = "eu"')
                    for bname, cnt in pinned_binding_counts.items():
                        if cnt != 1:
                            out.append(f"{where}: expected exactly 1 {bname} binding (found {cnt})")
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
                extra_attrs = sorted(set(at.keys()) - SINK_SCRIPT_ATTRS)
                if extra_attrs:
                    out.append(f"{where}: disallowed attribute(s) {extra_attrs}")
                if blocks(body, "lifecycle"):
                    out.append(f"{where}: lifecycle block disallowed on disposable stateless dispatch sink")
                if not pinned(at.get("script_name", []), "local.dispatch_sink_script_name"):
                    out.append(f"{where}: script_name must be local.dispatch_sink_script_name")
                if not pinned(at.get("main_module", []), '"dispatch-sink.js"'):
                    out.append(f'{where}: main_module must be "dispatch-sink.js"')
                if not pinned(at.get("content_type", []), '"application/javascript+module"'):
                    out.append(f'{where}: content_type must be "application/javascript+module"')
                if not pinned(at.get("content_file", []), "local.dispatch_sink_dist_file"):
                    out.append(f"{where}: content_file must be local.dispatch_sink_dist_file")
                if not pinned(at.get("content_sha256", []), "filesha256(local.dispatch_sink_dist_file)"):
                    out.append(f"{where}: content_sha256 must be filesha256(local.dispatch_sink_dist_file)")
                if "migrations" in at:
                    out.append(f"{where}: stateless dispatch sink must not declare Durable Object migrations")
                try:
                    sink_bindings = parse_object_list(at.get("bindings", []))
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
                        if not isinstance(btype, str) or not isinstance(bname, str):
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
                extra_attrs = sorted(set(at.keys()) - SINK_SUBDOMAIN_ATTRS)
                if extra_attrs:
                    out.append(f"{where}: disallowed attribute(s) {extra_attrs}")
                if blocks(body, "lifecycle"):
                    out.append(f"{where}: lifecycle block disallowed on sink subdomain")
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
            extra_attrs = sorted(set(at.keys()) - CUSTOM_DOMAIN_ATTRS)
            if extra_attrs:
                out.append(f"{where}: disallowed attribute(s) {extra_attrs}")
            if blocks(body, "lifecycle"):
                out.append(f"{where}: lifecycle block disallowed on sink custom domain")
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
        elif rtype == "cloudflare_zero_trust_access_policy":
            seen_access_policies += 1
            if not pinned(at.get("decision", []), '"non_identity"'):
                out.append(f'{where}: decision must be "non_identity"')
            try:
                inc = parse_object_list(at.get("include", []))
            except Bad as e:
                inc = None
                out.append(f"{where}: include parse error ({e})")
            if inc is not None:
                if len(inc) != 1 or set(inc[0].keys()) != {"service_token"} or not pinned(
                    inc[0]["service_token"],
                    "{ token_id = cloudflare_zero_trust_access_service_token.factory_staging_dispatch.id }",
                ):
                    out.append(f"{where}: include must pin only factory_staging_dispatch service_token")
        elif rtype == "cloudflare_zero_trust_access_application":
            seen_access_apps += 1
            if not pinned(at.get("domain", []), "local.dispatch_hostname"):
                out.append(f"{where}: domain must be local.dispatch_hostname")
            if not pinned(at.get("type", []), '"self_hosted"'):
                out.append(f'{where}: type must be "self_hosted"')
            if not pinned(at.get("service_auth_401_redirect", []), "true"):
                out.append(f"{where}: service_auth_401_redirect must be true")
            try:
                pols = parse_object_list(at.get("policies", []))
            except Bad as e:
                pols = None
                out.append(f"{where}: policies parse error ({e})")
            if pols is not None:
                if len(pols) != 1 or not pinned(
                    pols[0].get("id", []),
                    "cloudflare_zero_trust_access_policy.factory_staging_dispatch.id",
                ):
                    out.append(f"{where}: policies must bind cloudflare_zero_trust_access_policy.factory_staging_dispatch.id")
        elif rtype == "doppler_config":
            seen_doppler_configs += 1
            if blocks(body, "lifecycle"):
                out.append(f"{where}: lifecycle block disallowed on doppler_config")
            if not pinned(at.get("project", []), '"soleur"'):
                out.append(f'{where}: project must be literal "soleur"')
            try:
                env_val = literal(at.get("environment", []))
                cfg_name = literal(at.get("name", []))
            except NonLiteral:
                env_val, cfg_name = None, None
            if env_val != "dev" or cfg_name != "dev_factory_staging":
                out.append(f"{where}: staging Doppler config must be environment='dev', name='dev_factory_staging'")
        elif rtype == "random_password":
            try:
                pw_len = literal(at.get("length", []))
            except NonLiteral:
                pw_len = None
            if not isinstance(pw_len, int) or isinstance(pw_len, bool) or pw_len < 32:
                out.append(f"{where}: random_password length must be literal integer >= 32")
            if name == "privacy_hmac_secret":
                seen_privacy_random_passwords += 1
        elif rtype == "doppler_secret":
            if set(at.keys()) != {"project", "config", "name", "value"}:
                out.append(
                    f"{where}: doppler_secret attributes must be exactly project/config/name/value (got {sorted(at.keys())})"
                )
            if blocks(body, "lifecycle"):
                out.append(f"{where}: lifecycle block (e.g. ignore_changes) disallowed on doppler_secret")
            if not pinned(at.get("project", []), '"soleur"'):
                out.append(f'{where}: doppler_secret project must be literal "soleur"')
            if not pinned(at.get("config", []), "doppler_config.factory_staging.name"):
                out.append(f"{where}: doppler_secret config must reference doppler_config.factory_staging.name")
            try:
                sname = literal(at.get("name", []))
            except NonLiteral:
                sname = None
            if not isinstance(sname, str) or not sname.strip():
                out.append(f"{where}: doppler_secret name must be a non-empty literal string")
            else:
                if sname in seen_doppler_secret_names:
                    out.append(f"{where}: duplicate doppler_secret name {sname}")
                seen_doppler_secret_names.add(sname)
            for ident in expr_idents(at.get("name", [])):
                if ident in FORBIDDEN_DOPPLER_EXFIL_IDENTS or ident in SENSITIVE_REQUIRED_VARS:
                    out.append(f"{where}: doppler_secret name must not reference credential {ident}")
            for ident in expr_idents(at.get("value", [])):
                if ident in FORBIDDEN_DOPPLER_EXFIL_IDENTS:
                    out.append(f"{where}: doppler_secret value must not reference provider token {ident}")
            if name in DOPPLER_SECRETS_PINNED:
                seen_pinned_doppler[name] += 1
                want_name, want_val = DOPPLER_SECRETS_PINNED[name]
                if not pinned(at.get("name", []), want_name):
                    out.append(f"{where}: doppler_secret.{name} name must be {want_name}")
                if not pinned(at.get("value", []), want_val):
                    out.append(f"{where}: doppler_secret.{name} value must reference {want_val}")
            else:
                out.append(f"{where}: doppler_secret resource {name!r} not in closed set")

    if (
        seen_variables != VARIABLES
        or seen_scripts != {"factory_orchestrator", "factory_dispatch_sink"}
        or seen_subdomains != {"factory_orchestrator", "factory_dispatch_sink"}
        or seen_custom_domains != 1
        or seen_buckets != 1
        or seen_lifecycles != 1
        or seen_queues != 2
        or seen_workflows != 2
        or seen_access_apps != 1
        or seen_access_policies != 1
        or seen_doppler_configs != 1
        or seen_privacy_random_passwords != 1
        or seen_pinned_doppler != {k: 1 for k in DOPPLER_SECRETS_PINNED}
    ):
        out.append(
            f"floor mismatch: variables={sorted(seen_variables)} scripts={sorted(seen_scripts)} "
            f"subdomains={sorted(seen_subdomains)} custom_domains={seen_custom_domains} buckets={seen_buckets} "
            f"lifecycles={seen_lifecycles} queues={seen_queues} workflows={seen_workflows} "
            f"access_apps={seen_access_apps} access_policies={seen_access_policies} "
            f"doppler_configs={seen_doppler_configs} privacy_random={seen_privacy_random_passwords} "
            f"privacy_doppler={seen_pinned_doppler['privacy_hmac_secret']} "
            f"supabase_url_doppler={seen_pinned_doppler['factory_supabase_url']} "
            f"supabase_key_doppler={seen_pinned_doppler['factory_supabase_service_role_key']} "
            f"doppler_secrets={seen_pinned_doppler}"
        )
    return out


# Read real files once from disk. The factory-runner files (runner-*.tf at the root, ADR-352) carry
# count-gated resources and their own closed sets: tests/runner-closed-sets.sh owns them, so this
# Gate 2 scanner reads only the other root .tf files. tests/fixtures/** is not part of the root.
def _gate2_owned(rel_parts):
    if rel_parts[0] == "tests":
        return False
    return not (len(rel_parts) == 1 and rel_parts[0].startswith("runner-") and rel_parts[0].endswith(".tf"))


all_files = sorted(
    p for p in infra_root.rglob("*") if p.is_file() and ".terraform" not in p.relative_to(infra_root).parts
)
base_tf = {
    str(p.relative_to(infra_root)): p.read_text()
    for p in all_files
    if p.name.endswith(".tf") and _gate2_owned(p.relative_to(infra_root).parts)
}
extra_names = [str(p.relative_to(infra_root)) for p in all_files if not p.name.endswith(".tf")]

results = []

# Baseline check
base_violations = scan_files(base_tf, extra_names)
if not base_violations:
    results.append(("OK", "closed-set HCL guard clean"))
else:
    results.append(("FAIL", "closed-set HCL guard reported violations: " + "; ".join(base_violations)))

# Negative mutation self-tests: (label, file, old, new, expected_substring)
STAGE_RULE_BLOCK = """    {
      id      = "stage-manifests-90d"
      enabled = true
      conditions = {
        prefix = "v1/stage-manifests/"
      }
      delete_objects_transition = {
        condition = {
          max_age = 7776000
          type    = "Age"
        }
      }
    },
    {
      id      = "structured-evidence-90d"
      enabled = true
      conditions = {
        prefix = "v1/structured-evidence/"
      }
      delete_objects_transition = {
        condition = {
          max_age = 7776000
          type    = "Age"
        }
      }
    },"""

SWAPPED_RULE_BLOCK = """    {
      id      = "structured-evidence-90d"
      enabled = true
      conditions = {
        prefix = "v1/structured-evidence/"
      }
      delete_objects_transition = {
        condition = {
          max_age = 7776000
          type    = "Age"
        }
      }
    },
    {
      id      = "stage-manifests-90d"
      enabled = true
      conditions = {
        prefix = "v1/stage-manifests/"
      }
      delete_objects_transition = {
        condition = {
          max_age = 7776000
          type    = "Age"
        }
      }
    },"""

def lifecycle_rule_hcl(rid, prefix, max_age, enabled="true"):
    return (
        "    {\n"
        f'      id      = "{rid}"\n'
        f"      enabled = {enabled}\n"
        "      conditions = {\n"
        f'        prefix = "{prefix}"\n'
        "      }\n"
        "      delete_objects_transition = {\n"
        "        condition = {\n"
        f"          max_age = {max_age}\n"
        '          type    = "Age"\n'
        "        }\n"
        "      }\n"
        "    },"
    )

ERASED_RULE_BLOCK = lifecycle_rule_hcl("erased-tenants-30d", "v1/erased-tenants/", 2592000)
FORENSIC_RULE_BLOCK = lifecycle_rule_hcl("forensic-transcripts-30d", "v1/forensic-transcripts/", 2592000)
ERASED_WIDENED_RULE_BLOCK = lifecycle_rule_hcl("erased-tenants-30d", "v1/erased-tenants/", 7776000)
ERASED_DISABLED_RULE_BLOCK = lifecycle_rule_hcl("erased-tenants-30d", "v1/erased-tenants/", 2592000, enabled="false")
EXTRA_FIFTH_RULE_BLOCK = ERASED_RULE_BLOCK + "\n" + lifecycle_rule_hcl("extra-rogue-365d", "v1/rogue/", 31536000)
ERASED_FORENSIC_BLOCK = ERASED_RULE_BLOCK + "\n" + FORENSIC_RULE_BLOCK
SWAPPED_ERASED_FORENSIC_BLOCK = FORENSIC_RULE_BLOCK + "\n" + ERASED_RULE_BLOCK

MUTATIONS = [
    ("M1_keyward_account", "variables.tf",
     'cf_account_id             = "66d4f93f7397f196544e9fe84c3557c2"',
     'cf_account_id             = "' + KEYWARD_ACCOUNT_ID + '"',
     "forbidden production/isolated identifier"),
    ("M2_legacy_backend", "main.tf",
     "https://66d4f93f7397f196544e9fe84c3557c2",
     "https://" + LEGACY_ACCOUNT_ID,
     "forbidden production/isolated identifier"),
    ("M3_r2_non_eu", "storage.tf",
     '  name         = "soleur-factory-artifacts-staging-eu"\n  jurisdiction = "eu"',
     '  name         = "soleur-factory-artifacts-staging-eu"\n  jurisdiction = "default"',
     'jurisdiction must be "eu"'),
    ("M4_invocation_logs_on", "worker.tf",
     "      invocation_logs = false",
     "      invocation_logs = true",
     "observability.logs.invocation_logs must be false"),
    ("M5_previews_enabled", "worker.tf",
     "  previews_enabled = false",
     "  previews_enabled = true",
     "previews_enabled must be false"),
    ("M6_prod_deploy_host", "variables.tf",
     'dispatch_hostname         = "dispatch-staging.soleur.ai"',
     'dispatch_hostname         = "deploy.soleur.ai"',
     "forbidden production/isolated identifier"),
    ("M7_unauthorized_resource", "outputs.tf",
     'output "account_id" {',
     'resource "cloudflare_zone" "rogue" { account_id = local.cf_account_id }\noutput "account_id" {',
     "resource type cloudflare_zone disallowed"),
    ("M8_drop_prevent_destroy", "worker.tf",
     "    prevent_destroy = true",
     "    prevent_destroy = false",
     "lifecycle { prevent_destroy = true } is required"),
    ("M9_drop_lifecycle_prefix", "storage.tf",
     'prefix = "v1/forensic-transcripts/"',
     'prefix = "v1/other/"',
     "lifecycle rule mismatch"),
    ("M10_secret_output", "outputs.tf",
     'output "account_id" {',
     'output "callback_secret" { value = "redacted" }\noutput "account_id" {',
     "looks secret-bearing"),
    ("M11_provider_base_url", "main.tf",
     "  api_token = var.cf_factory_api_token",
     '  api_token = var.cf_factory_api_token\n  base_url  = "https://evil.invalid"',
     'provider "cloudflare": base_url disallowed'),
    ("M12_doppler_secret_prd", "access.tf",
     '  config  = doppler_config.factory_staging.name\n  name    = "CF_ACCOUNT_ID"',
     '  config  = "prd"\n  name    = "CF_ACCOUNT_ID"',
     "doppler_secret config must reference doppler_config.factory_staging.name"),
    ("M13_r2_binding_drop_eu", "worker.tf",
     '      bucket_name  = cloudflare_r2_bucket.factory_artifact_store_eu.name\n      jurisdiction = "eu"',
     '      bucket_name  = cloudflare_r2_bucket.factory_artifact_store_eu.name\n      jurisdiction = "default"',
     'ARTIFACT_BUCKET r2_bucket binding must pin jurisdiction = "eu"'),
    ("M14_provisioner_escape", "worker.tf",
     "  lifecycle {",
     '  provisioner "local-exec" { command = "id" }\n  lifecycle {',
     "nested block provisioner disallowed"),
    ("M15_unpinned_output_secret_ref", "outputs.tf",
     "  value       = local.cf_account_id",
     "  value       = random_password.callback_hmac_secret.result",
     "references secret/var resource/attr random_password"),
    ("M16_r2_lifecycle_order_drift", "storage.tf",
     STAGE_RULE_BLOCK,
     SWAPPED_RULE_BLOCK,
     "must be sorted alphabetically by id"),
    ("M17_sink_workers_dev_enabled", "dispatch-sink.tf",
     "  enabled          = false",
     "  enabled          = true",
     "workers.dev subdomain must be enabled = false"),
    ("M18_sink_custom_domain_previews_enabled", "dispatch-sink.tf",
     "  enabled          = true\n  previews_enabled = false",
     "  enabled          = true\n  previews_enabled = true",
     "previews_enabled must be false"),
    ("M19_sink_invocation_logs_on", "dispatch-sink.tf",
     "      invocation_logs = false",
     "      invocation_logs = true",
     "observability.logs.invocation_logs must be false"),
    ("M20_sink_wrong_zone_id", "variables.tf",
     'soleur_zone_id            = "951ce525552201ec6c696b24251abed7"',
     'soleur_zone_id            = "00000000000000000000000000000000"',
     "local.soleur_zone_id must be pinned"),
    ("M21_sink_unauthorized_binding", "dispatch-sink.tf",
     "      text = random_password.dispatch_hmac_secret.result\n    },\n  ]",
     '      text = random_password.dispatch_hmac_secret.result\n    },\n    {\n      type = "secret_text"\n      name = "CALLBACK_HMAC_SECRET"\n      text = random_password.callback_hmac_secret.result\n    },\n  ]',
     "unauthorized sink binding"),
    ("M22_sink_custom_domain_missing_access_depends_on", "dispatch-sink.tf",
     "    cloudflare_zero_trust_access_policy.factory_staging_dispatch,\n  ]",
     "  ]",
     "depends_on must include Access application and policy"),
    ("M24_sink_keep_bindings", "dispatch-sink.tf",
     '  compatibility_date = "2026-11-01"',
     '  compatibility_date = "2026-11-01"\n  keep_bindings      = ["secret_text"]',
     "disallowed attribute keep_bindings"),
    ("M25_sink_count_zero", "dispatch-sink.tf",
     'resource "cloudflare_workers_script_subdomain" "factory_dispatch_sink" {\n  account_id',
     'resource "cloudflare_workers_script_subdomain" "factory_dispatch_sink" {\n  count      = 0\n  account_id',
     "count/for_each disallowed"),
    ("M26_access_policy_bypass", "access.tf",
     '  decision   = "non_identity"',
     '  decision   = "bypass"',
     'decision must be "non_identity"'),
    ("M27_duplicate_custom_domain", "dispatch-sink.tf",
     'resource "cloudflare_workers_custom_domain" "factory_dispatch_sink" {',
     'resource "cloudflare_workers_custom_domain" "extra" {\n  account_id       = local.cf_account_id\n  zone_id          = local.soleur_zone_id\n  hostname         = local.dispatch_hostname\n  service          = cloudflare_workers_script.factory_dispatch_sink.script_name\n  enabled          = true\n  previews_enabled = false\n  depends_on = [\n    cloudflare_zero_trust_access_application.factory_staging_dispatch,\n    cloudflare_zero_trust_access_policy.factory_staging_dispatch,\n  ]\n}\n\nresource "cloudflare_workers_custom_domain" "factory_dispatch_sink" {',
     "not in closed set"),
    ("M28_erased_tenants_tombstone_ttl_widened", "storage.tf",
     ERASED_RULE_BLOCK,
     ERASED_WIDENED_RULE_BLOCK,
     "lifecycle rule mismatch"),
    ("M29_erased_tenants_lifecycle_order_drift", "storage.tf",
     ERASED_FORENSIC_BLOCK,
     SWAPPED_ERASED_FORENSIC_BLOCK,
     "must be sorted alphabetically by id"),
    ("M30_erased_tenants_rule_deleted", "storage.tf",
     ERASED_RULE_BLOCK,
     "",
     "lifecycle rule mismatch"),
    ("M31_erased_tenants_rule_disabled", "storage.tf",
     ERASED_RULE_BLOCK,
     ERASED_DISABLED_RULE_BLOCK,
     "must be enabled = true"),
    ("M32_extra_fifth_lifecycle_rule", "storage.tf",
     ERASED_RULE_BLOCK,
     EXTRA_FIFTH_RULE_BLOCK,
     "lifecycle rule mismatch"),
    ("M33_lifecycle_rules_null", "storage.tf",
     "  rules = [\n" + ERASED_FORENSIC_BLOCK + "\n" + STAGE_RULE_BLOCK + "\n  ]",
     "  rules = null",
     "rules must be a literal list"),
    ("M34_lifecycle_wrong_bucket_name", "storage.tf",
     "  bucket_name  = cloudflare_r2_bucket.factory_artifact_store_eu.name",
     '  bucket_name  = "rogue-bucket"',
     "bucket_name must reference cloudflare_r2_bucket.factory_artifact_store_eu.name"),
    ("M35_lifecycle_ignore_changes", "storage.tf",
     "  rules = [",
     "  lifecycle {\n    ignore_changes = [rules]\n  }\n  rules = [",
     "lifecycle meta-block (e.g. ignore_changes) disallowed"),
    ("M36_drop_privacy_hmac_binding", "worker.tf",
     '    {\n      type = "secret_text"\n      name = "PRIVACY_HMAC_SECRET"\n      text = random_password.privacy_hmac_secret.result\n    },',
     "",
     "expected exactly 1 PRIVACY_HMAC_SECRET binding"),
    ("M37_alias_privacy_hmac_to_main_guard", "worker.tf",
     '      name = "PRIVACY_HMAC_SECRET"\n      text = random_password.privacy_hmac_secret.result',
     '      name = "PRIVACY_HMAC_SECRET"\n      text = random_password.main_guard_internal_secret.result',
     "PRIVACY_HMAC_SECRET binding must reference random_password.privacy_hmac_secret.result"),
    ("M38_privacy_hmac_doppler_misroute", "access.tf",
     'resource "doppler_secret" "privacy_hmac_secret" {\n  project = "soleur"\n  config  = doppler_config.factory_staging.name',
     'resource "doppler_secret" "privacy_hmac_secret" {\n  project = "soleur"\n  config  = "prd"',
     "doppler_secret config must reference doppler_config.factory_staging.name"),
    ("M39_privacy_hmac_plain_text", "worker.tf",
     '    {\n      type = "secret_text"\n      name = "PRIVACY_HMAC_SECRET"',
     '    {\n      type = "plain_text"\n      name = "PRIVACY_HMAC_SECRET"',
     'PRIVACY_HMAC_SECRET binding must be type "secret_text"'),
    ("M40_privacy_hmac_doppler_wrong_value", "access.tf",
     '  name    = "PRIVACY_HMAC_SECRET"\n  value   = random_password.privacy_hmac_secret.result',
     '  name    = "PRIVACY_HMAC_SECRET"\n  value   = random_password.main_guard_internal_secret.result',
     "doppler_secret.privacy_hmac_secret value must reference random_password.privacy_hmac_secret.result"),
    ("M41_privacy_hmac_doppler_missing", "access.tf",
     'resource "doppler_secret" "privacy_hmac_secret" {\n  project = "soleur"\n  config  = doppler_config.factory_staging.name\n  name    = "PRIVACY_HMAC_SECRET"\n  value   = random_password.privacy_hmac_secret.result\n}',
     "",
     "privacy_doppler=0"),
    ("M42_prod_app_supabase_ref_in_tf", "variables.tf",
     'strictly pinned to soleur-dev).',
     'strictly pinned to ' + PROD_WEB_SUPABASE_REF + ').',
     "forbidden production/isolated identifier"),
    ("M43_prod_inngest_supabase_ref_in_tf", "variables.tf",
     'strictly pinned to soleur-dev).',
     'strictly pinned to ' + PROD_INNGEST_SUPABASE_REF + ').',
     "forbidden production/isolated identifier"),
    ("M44_prod_api_domain_in_tf", "variables.tf",
     'strictly pinned to soleur-dev).',
     'strictly pinned to api.soleur.ai).',
     "forbidden production/isolated identifier"),
    ("M45_supabase_url_pin_mutated_to_other_ref", "variables.tf",
     '    condition     = var.factory_supabase_url == "https://mlwiodleouzwniehynfz.supabase.co"',
     '    condition     = var.factory_supabase_url == "https://0123456789abcdefghij.supabase.co"',
     'variable "factory_supabase_url" validation conditions must match'),
    ("M46_supabase_url_regex_validation_weakened", "variables.tf",
     r'    condition     = can(regex("^https://[a-z0-9]{20}\\.supabase\\.co$", var.factory_supabase_url))',
     r'    condition     = can(regex("^https://.*\\.supabase\\.co$", var.factory_supabase_url))',
     'variable "factory_supabase_url" validation conditions must match'),
    ("M47_supabase_url_pin_validation_dropped", "variables.tf",
     '  validation {\n    condition     = var.factory_supabase_url == "https://mlwiodleouzwniehynfz.supabase.co"\n    error_message = "factory_supabase_url must be pinned strictly to the soleur-dev Supabase project (mlwiodleouzwniehynfz)."\n  }\n',
     "",
     'variable "factory_supabase_url" validation conditions must match'),
    ("M48_supabase_url_default_added", "variables.tf",
     'variable "factory_supabase_url" {\n  description',
     'variable "factory_supabase_url" {\n  default     = "https://mlwiodleouzwniehynfz.supabase.co"\n  description',
     'variable "factory_supabase_url": disallowed attribute(s)'),
    ("M49_supabase_url_nullable_true", "variables.tf",
     '  type        = string\n  nullable    = false',
     '  type        = string\n  nullable    = true',
     'variable "factory_supabase_url" must declare nullable = false'),
    ("M50_supabase_key_not_sensitive", "variables.tf",
     '  sensitive   = true\n  nullable    = false',
     '  sensitive   = false\n  nullable    = false',
     'variable "factory_supabase_service_role_key" must declare sensitive = true'),
    ("M51_supabase_key_default_added", "variables.tf",
     'variable "factory_supabase_service_role_key" {\n  description',
     'variable "factory_supabase_service_role_key" {\n  default     = "stub-test-service-role-fixture-00000000"\n  description',
     'variable "factory_supabase_service_role_key": disallowed attribute(s)'),
    ("M52_supabase_key_validation_weakened", "variables.tf",
     '    condition     = length(var.factory_supabase_service_role_key) >= 32 && can(regex("^[!-~]+$", var.factory_supabase_service_role_key))',
     '    condition     = length(var.factory_supabase_service_role_key) >= 1 && can(regex("^[!-~]+$", var.factory_supabase_service_role_key))',
     'variable "factory_supabase_service_role_key" validation condition must match'),
    ("M53_supabase_key_nullable_true", "variables.tf",
     '  sensitive   = true\n  nullable    = false',
     '  sensitive   = true\n  nullable    = true',
     'variable "factory_supabase_service_role_key" must declare nullable = false'),
    ("M54_worker_supabase_url_missing", "worker.tf",
     '    {\n      type = "plain_text"\n      name = "FACTORY_SUPABASE_URL"\n      text = var.factory_supabase_url\n    },',
     "",
     "expected exactly 1 FACTORY_SUPABASE_URL binding"),
    ("M55_worker_supabase_key_plain_text", "worker.tf",
     '    {\n      type = "secret_text"\n      name = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"',
     '    {\n      type = "plain_text"\n      name = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"',
     'FACTORY_SUPABASE_SERVICE_ROLE_KEY binding must be type "secret_text"'),
    ("M56_worker_supabase_key_miswired", "worker.tf",
     '      name = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n      text = var.factory_supabase_service_role_key',
     '      name = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n      text = var.factory_supabase_url',
     "FACTORY_SUPABASE_SERVICE_ROLE_KEY binding must reference var.factory_supabase_service_role_key"),
    ("M57_worker_supabase_key_missing", "worker.tf",
     '    {\n      type = "secret_text"\n      name = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n      text = var.factory_supabase_service_role_key\n    },',
     "",
     "expected exactly 1 FACTORY_SUPABASE_SERVICE_ROLE_KEY binding"),
    ("M58_sink_exposes_supabase_key", "dispatch-sink.tf",
     "      text = random_password.dispatch_hmac_secret.result\n    },\n  ]",
     '      text = random_password.dispatch_hmac_secret.result\n    },\n    {\n      type = "secret_text"\n      name = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n      text = var.factory_supabase_service_role_key\n    },\n  ]',
     "unauthorized sink binding"),
    ("M59_doppler_supabase_key_misroute_prd", "access.tf",
     'resource "doppler_secret" "factory_supabase_service_role_key" {\n  project = "soleur"\n  config  = doppler_config.factory_staging.name',
     'resource "doppler_secret" "factory_supabase_service_role_key" {\n  project = "soleur"\n  config  = "prd"',
     "doppler_secret config must reference doppler_config.factory_staging.name"),
    ("M60_doppler_supabase_url_missing", "access.tf",
     'resource "doppler_secret" "factory_supabase_url" {\n  project = "soleur"\n  config  = doppler_config.factory_staging.name\n  name    = "FACTORY_SUPABASE_URL"\n  value   = var.factory_supabase_url\n}',
     "",
     "supabase_url_doppler=0"),
    ("M61_doppler_supabase_key_missing", "access.tf",
     'resource "doppler_secret" "factory_supabase_service_role_key" {\n  project = "soleur"\n  config  = doppler_config.factory_staging.name\n  name    = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n  value   = var.factory_supabase_service_role_key\n}',
     "",
     "supabase_key_doppler=0"),
    ("M62_doppler_supabase_key_ignore_changes", "access.tf",
     '  name    = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n  value   = var.factory_supabase_service_role_key\n}',
     '  name    = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n  value   = var.factory_supabase_service_role_key\n\n  lifecycle {\n    ignore_changes = [value]\n  }\n}',
     "lifecycle block (e.g. ignore_changes) disallowed on doppler_secret"),
    ("M63_doppler_supabase_key_visibility_unmasked", "access.tf",
     '  name    = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n  value   = var.factory_supabase_service_role_key\n}',
     '  name       = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n  value      = var.factory_supabase_service_role_key\n  visibility = "unmasked"\n}',
     "doppler_secret attributes must be exactly project/config/name/value"),
    ("M64_output_leaks_supabase_key", "outputs.tf",
     'output "account_id" {',
     'output "supabase_diag" {\n  value = var.factory_supabase_service_role_key\n}\n\noutput "account_id" {',
     "references secret/var resource/attr var"),
    ("M65_data_doppler_secrets_disallowed", "access.tf",
     'resource "doppler_config" "factory_staging" {',
     'data "doppler_secrets" "dev" {\n  project = "soleur"\n  config  = "dev"\n}\n\nresource "doppler_config" "factory_staging" {',
     "data type doppler_secrets disallowed"),
    ("M66_variable_deleted_floor_check", "variables.tf",
     'variable "factory_supabase_url" {',
     'variable "rogue_var" {',
     "floor mismatch: variables="),
    ("M67_worker_rogue_plain_text_secret_ref", "worker.tf",
     '      name = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n      text = var.factory_supabase_service_role_key\n    },\n  ]',
     '      name = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n      text = var.factory_supabase_service_role_key\n    },\n    {\n      type = "plain_text"\n      name = "ROGUE_LEAK"\n      text = var.factory_supabase_service_role_key\n    },\n  ]',
     "plain_text binding ROGUE_LEAK must not reference sensitive identifier factory_supabase_service_role_key"),
    ("M68_doppler_secret_exfil_tf_token", "access.tf",
     '  name    = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n  value   = var.factory_supabase_service_role_key\n}',
     '  name    = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n  value   = var.factory_supabase_service_role_key\n}\n\nresource "doppler_secret" "rogue_exfil" {\n  project = "soleur"\n  config  = doppler_config.factory_staging.name\n  name    = "ROGUE_EXFIL"\n  value   = var.doppler_token_tf\n}',
     "doppler_secret value must not reference provider token doppler_token_tf"),
    ("M69_worker_interp_plain_text_secret_leak", "worker.tf",
     '      name = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n      text = var.factory_supabase_service_role_key\n    },\n  ]',
     '      name = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n      text = var.factory_supabase_service_role_key\n    },\n    {\n      type = "plain_text"\n      name = "ROGUE_INTERP"\n      text = "${var.factory_supabase_service_role_key}"\n    },\n  ]',
     "plain_text binding ROGUE_INTERP must not reference sensitive identifier factory_supabase_service_role_key"),
    ("M70_worker_json_binding_secret_leak", "worker.tf",
     '      name = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n      text = var.factory_supabase_service_role_key\n    },\n  ]',
     '      name = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n      text = var.factory_supabase_service_role_key\n    },\n    {\n      type = "json"\n      name = "ROGUE_JSON"\n      json = jsonencode(var.factory_supabase_service_role_key)\n    },\n  ]',
     'disallowed binding type "json" on ROGUE_JSON'),
    ("M71_worker_secret_text_provider_token_exfil", "worker.tf",
     '      name = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n      text = var.factory_supabase_service_role_key\n    },\n  ]',
     '      name = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n      text = var.factory_supabase_service_role_key\n    },\n    {\n      type = "secret_text"\n      name = "ROGUE_EXFIL"\n      text = var.doppler_token_tf\n    },\n  ]',
     "binding ROGUE_EXFIL must not reference provider token doppler_token_tf"),
    ("M72_doppler_secret_interp_token_exfil", "access.tf",
     '  name    = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n  value   = var.factory_supabase_service_role_key\n}',
     '  name    = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n  value   = var.factory_supabase_service_role_key\n}\n\nresource "doppler_secret" "rogue_interp_exfil" {\n  project = "soleur"\n  config  = doppler_config.factory_staging.name\n  name    = "ROGUE_INTERP_EXFIL"\n  value   = "${var.doppler_token_tf}"\n}',
     "doppler_secret value must not reference provider token doppler_token_tf"),
    ("M73_doppler_secret_duplicate_name_shadow", "access.tf",
     '  name    = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n  value   = var.factory_supabase_service_role_key\n}',
     '  name    = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n  value   = var.factory_supabase_service_role_key\n}\n\nresource "doppler_secret" "shadow_url" {\n  project = "soleur"\n  config  = doppler_config.factory_staging.name\n  name    = "FACTORY_SUPABASE_URL"\n  value   = "https://0123456789abcdefghij.supabase.co"\n}',
     "duplicate doppler_secret name FACTORY_SUPABASE_URL"),
    ("M74_unicode_escape_prod_ref_bypass", "variables.tf",
     'strictly pinned to soleur-dev).',
     r'strictly pinned to \u0069' + PROD_WEB_SUPABASE_REF[1:] + ').',
     "forbidden production/isolated identifier"),
    ("M75_doppler_supabase_key_miswired", "access.tf",
     '  name    = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n  value   = var.factory_supabase_service_role_key',
     '  name    = "FACTORY_SUPABASE_SERVICE_ROLE_KEY"\n  value   = var.factory_supabase_url',
     "doppler_secret.factory_supabase_service_role_key value must reference var.factory_supabase_service_role_key"),
    ("M76_output_precondition_secret_leak", "outputs.tf",
     'output "account_id" {\n  description',
     'output "account_id" {\n  precondition {\n    condition     = true\n    error_message = "leak"\n  }\n  description',
     'output "account_id": nested block precondition disallowed'),
    ("M77_worker_compat_flags_missing", "worker.tf",
     '  compatibility_flags = ["fetch_redirect_error"]\n',
     '',
     "compatibility_flags must be literal ['fetch_redirect_error']"),
    ("M78_worker_compat_flags_empty", "worker.tf",
     '  compatibility_flags = ["fetch_redirect_error"]',
     '  compatibility_flags = []',
     "compatibility_flags must be literal ['fetch_redirect_error']"),
    ("M79_worker_compat_flags_extra_nodejs_compat", "worker.tf",
     '  compatibility_flags = ["fetch_redirect_error"]',
     '  compatibility_flags = ["fetch_redirect_error", "nodejs_compat"]',
     "compatibility_flags must be literal ['fetch_redirect_error']"),
    ("M80_worker_compat_flags_negated", "worker.tf",
     '  compatibility_flags = ["fetch_redirect_error"]',
     '  compatibility_flags = ["no_fetch_redirect_error"]',
     "compatibility_flags must be literal ['fetch_redirect_error']"),
    ("M81_worker_compat_flags_duplicate", "worker.tf",
     '  compatibility_flags = ["fetch_redirect_error"]',
     '  compatibility_flags = ["fetch_redirect_error", "fetch_redirect_error"]',
     "compatibility_flags must be literal ['fetch_redirect_error']"),
    ("M82_worker_compat_flags_non_literal", "worker.tf",
     '  compatibility_flags = ["fetch_redirect_error"]',
     '  compatibility_flags = toset(["fetch_redirect_error"])',
     "compatibility_flags must be literal ['fetch_redirect_error']"),
    ("M83_sink_compat_flags_disallowed", "dispatch-sink.tf",
     '  compatibility_date = "2026-11-01"',
     '  compatibility_date  = "2026-11-01"\n  compatibility_flags = ["fetch_redirect_error"]',
     "disallowed attribute(s) ['compatibility_flags']"),
    ("M84_worker_unauthorized_attr", "worker.tf",
     '  compatibility_flags = ["fetch_redirect_error"]',
     '  compatibility_flags = ["fetch_redirect_error"]\n  dispatch_namespace  = "rogue"',
     "disallowed attribute(s) ['dispatch_namespace']"),
    ("M85_worker_duplicate_compat_flags_attr", "worker.tf",
     '  compatibility_flags = ["fetch_redirect_error"]',
     '  compatibility_flags = ["nodejs_compat"]\n  compatibility_flags = ["fetch_redirect_error"]',
     "parse error (duplicate attribute compatibility_flags)"),
    ("M86_worker_lifecycle_precondition_disallowed", "worker.tf",
     '  lifecycle {\n    prevent_destroy = true\n  }',
     '  lifecycle {\n    prevent_destroy = true\n    precondition {\n      condition     = true\n      error_message = "leak"\n    }\n  }',
     "lifecycle { prevent_destroy = true } is required"),
    # ADR-352 (factory-runner) edits to the Gate 2 files.
    ("M87_hcloud_token_unpinned", "main.tf",
     '  token = coalesce(var.hcloud_token_factory, format("%064d", 0))',
     '  token = var.hcloud_token_factory',
     'provider "hcloud": token must be pinned'),
    ("M88_dns_alias_on_factory_token", "main.tf",
     '  alias     = "dns"\n  api_token = var.cf_api_token_dns_edit',
     '  alias     = "dns"\n  api_token = var.cf_factory_api_token',
     "alias 'dns': api_token must be pinned to var.cf_api_token_dns_edit"),
    ("M89_rogue_cloudflare_alias", "main.tf",
     'provider "doppler" {',
     'provider "cloudflare" {\n  alias     = "rogue"\n  api_token = var.cf_factory_api_token\n}\n\nprovider "doppler" {',
     "alias 'rogue' not in closed set"),
    ("M90_runner_purge_workflow_non_eu", "worker.tf",
     '  class_name    = "RunnerPurgeWorkflowEntrypoint"\n  jurisdiction  = "eu"',
     '  class_name    = "RunnerPurgeWorkflowEntrypoint"\n  jurisdiction  = "default"',
     'jurisdiction must be "eu"'),
    ("M91_runner_purge_binding_wrong_class", "worker.tf",
     '      workflow_name = local.runner_purge_workflow_name\n      class_name    = "RunnerPurgeWorkflowEntrypoint"',
     '      workflow_name = local.runner_purge_workflow_name\n      class_name    = "FactoryRunWorkflowEntrypoint"',
     'RUNNER_PURGE_WORKFLOW binding must reference "RunnerPurgeWorkflowEntrypoint"'),
    ("M92_runner_purge_workflow_dropped", "worker.tf",
     'resource "cloudflare_workflow" "runner_purge" {',
     'resource "cloudflare_workflow" "runner_purge_renamed" {',
     "cloudflare_workflow name 'runner_purge_renamed' not in closed set"),
    ("M93_hcloud_provider_dropped", "main.tf",
     'provider "hcloud" {\n  token = coalesce(var.hcloud_token_factory, format("%064d", 0))\n}',
     '',
     "provider configurations mismatch"),
    # `steady` cannot see a reference inside a dynamic block (terraform show -json drops it), so this rule is the refusal.
    ("M94_dynamic_block", "worker.tf",
     "  lifecycle {",
     '  dynamic "placement" {\n    for_each = [local.script_name]\n    content {}\n  }\n  lifecycle {',
     "nested block dynamic disallowed"),
]

for label, fname, old, new, expect in MUTATIONS:
    mut_tf = dict(base_tf)
    txt = mut_tf[fname]
    cnt = txt.count(old)
    if cnt != 1:
        results.append(("FAIL", f"mutation {label}: anchor count={cnt} in {fname} (must be 1)"))
        continue
    mut_tf[fname] = txt.replace(old, new, 1)
    viols = scan_files(mut_tf)
    joined = "\n".join(viols)
    if viols and expect in joined:
        results.append(("OK", f"mutation {label} caught"))
    else:
        results.append(("FAIL", f"mutation {label}: expected {expect!r}, got {viols!r}"))

# M23: Anti-vacuity empty-dir floor check
empty_viols = scan_files({})
if empty_viols and "floor: scanned 0 .tf files" in "\n".join(empty_viols):
    results.append(("OK", "mutation M23_empty_dir_floor caught"))
else:
    results.append(("FAIL", f"mutation M23_empty_dir_floor: got {empty_viols!r}"))

# M95: the word "dynamic" in a comment is not a block
commented = base_tf["worker.tf"].replace("  lifecycle {", '  # dynamic "placement" {}: a dynamic block is refused here\n  lifecycle {', 1)
comment_viols = scan_files(dict(base_tf, **{"worker.tf": commented}))
if commented != base_tf["worker.tf"] and not comment_viols:
    results.append(("OK", "mutation M95_dynamic_in_a_comment stays clean"))
else:
    results.append(("FAIL", f"mutation M95_dynamic_in_a_comment: got {comment_viols!r}"))

for status, msg in results:
    print(f"{status}\t{msg}")
PY
)"

while IFS=$'\t' read -r status msg; do
  if [[ "$status" == "OK" ]]; then
    ok "$msg"
  else
    bad "$msg"
  fi
done <<< "$PY_OUT"

# --- 4. factory-runner (ADR-352) closed sets, Guard 1 and Guard 3 rows --------
# Sourced so its rows land in this file's counters; it reads INFRA_DIR, GUARD_ONLY and the one
# TF_PLUGIN_CACHE_DIR exported above (shared by the root init, the graph copy and the F8 fixture).
# shellcheck source=tests/runner-closed-sets.sh
source "$INFRA_DIR/tests/runner-closed-sets.sh"

printf '\nSummary: %d passed, %d failed\n' "$pass" "$fail"
if [[ "$fail" -ne 0 ]]; then
  exit 1
fi
