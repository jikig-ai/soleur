#!/usr/bin/env bash
# #9294 PR-1: prove the webhook HMAC rotation render is dual-secret without
# weakening the empty-next steady state. This is a render-contract test: it
# interprets the Terraform template directives exactly for the one conditional
# shape hooks.json.tmpl is allowed to use, parses the result as JSON, and checks
# every hook's trigger rule. No credential values are used.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOKS="$SCRIPT_DIR/hooks.json.tmpl"
SERVER="$SCRIPT_DIR/server.tf"
VARIABLES="$SCRIPT_DIR/variables.tf"
CLOUD_INIT="$SCRIPT_DIR/cloud-init.yml"
BOOTSTRAP="$SCRIPT_DIR/soleur-host-bootstrap.sh"

PASS=0
FAIL=0
pass() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
check() {
  local desc="$1"; shift
  if "$@" >/dev/null 2>&1; then pass "$desc"; else fail "$desc"; fi
}

render_and_grade() {
  local mode="$1"
  python3 - "$HOOKS" "$mode" <<'PY'
import json, sys

src = open(sys.argv[1]).read()
mode = sys.argv[2]
primary = "a" * 64
next_secret = "b" * 64 if mode == "dual" else ""
active = bool(next_secret)
out = []
in_cond = False
suppress = False
for line in src.splitlines(keepends=True):
    stripped = line.strip()
    if stripped == '%{ if webhook_deploy_secret_next != "" }':
        if in_cond:
            raise SystemExit("nested webhook_deploy_secret_next conditional")
        in_cond = True
        suppress = not active
        continue
    if stripped == "%{ else }":
        if not in_cond:
            raise SystemExit("else outside webhook_deploy_secret_next conditional")
        suppress = active
        continue
    if stripped == "%{ endif }":
        if not in_cond:
            raise SystemExit("endif outside webhook_deploy_secret_next conditional")
        in_cond = False
        suppress = False
        continue
    if not suppress:
        out.append(line)
if in_cond:
    raise SystemExit("unterminated webhook_deploy_secret_next conditional")
rendered = "".join(out)
rendered = rendered.replace("${jsonencode(webhook_deploy_secret)}", json.dumps(primary))
rendered = rendered.replace("${jsonencode(webhook_deploy_secret_next)}", json.dumps(next_secret))
hooks = json.loads(rendered)
if len(hooks) != 14:
    raise SystemExit(f"expected 14 hooks, got {len(hooks)}")
for hook in hooks:
    if hook.get("trigger-signature-soft-failures") is not True:
        raise SystemExit(f"{hook.get('id')}: trigger-signature-soft-failures is not true")
    rule = hook.get("trigger-rule")
    if active:
        choices = rule.get("or") if isinstance(rule, dict) else None
        if not isinstance(choices, list) or len(choices) != 2:
            raise SystemExit(f"{hook.get('id')}: dual render is not a two-arm or rule")
        secrets = []
        for choice in choices:
            match = choice.get("match") if isinstance(choice, dict) else None
            if not isinstance(match, dict):
                raise SystemExit(f"{hook.get('id')}: dual arm lacks match")
            if match.get("type") != "payload-hmac-sha256":
                raise SystemExit(f"{hook.get('id')}: dual arm is not payload-hmac-sha256")
            if match.get("parameter") != {"source": "header", "name": "X-Signature-256"}:
                raise SystemExit(f"{hook.get('id')}: dual arm does not read X-Signature-256")
            secrets.append(match.get("secret"))
        if secrets != [primary, next_secret]:
            raise SystemExit(f"{hook.get('id')}: dual arms are not primary then next")
    else:
        choices = rule.get("or") if isinstance(rule, dict) else None
        if not isinstance(choices, list) or len(choices) != 1:
            raise SystemExit(f"{hook.get('id')}: steady-state render is not a one-arm or rule")
        match = choices[0].get("match") if isinstance(choices[0], dict) else None
        if not isinstance(match, dict):
            raise SystemExit(f"{hook.get('id')}: steady-state arm lacks match")
        if match.get("type") != "payload-hmac-sha256" or match.get("secret") != primary:
            raise SystemExit(f"{hook.get('id')}: steady-state primary HMAC missing")
        if match.get("parameter") != {"source": "header", "name": "X-Signature-256"}:
            raise SystemExit(f"{hook.get('id')}: steady-state rule does not read X-Signature-256")
if not active and "${jsonencode(webhook_deploy_secret_next)}" in rendered:
    raise SystemExit("empty-next render still carries the next-secret placeholder")
print(f"{mode}: ok")
PY
}

echo "webhook dual-secret render contract"

check "variables.tf declares sensitive webhook_deploy_secret_next" \
  grep -q '^variable "webhook_deploy_secret_next"' "$VARIABLES"
check "server.tf passes the next secret into the delivered hooks render" \
  grep -q 'webhook_deploy_secret_next = var.webhook_deploy_secret_next' "$SERVER"
check "server.tf has keyless dual and empty hooks renders" \
  bash -c 'grep -q "hooks_json_keyless = templatefile" "$1" && grep -q "hooks_json_keyless_empty = templatefile" "$1" && test "$(grep -c "local.hooks_json_keyless_empty," "$1")" -eq 3' _ "$SERVER"
check "deploy triggers carry the committed webhook_secret_generation literal" \
  grep -q 'webhook_secret_generation=0' "$SERVER"
check "cloud-init passes WEBHOOK_DEPLOY_SECRET_NEXT to the fresh-host bootstrap" \
  grep -q "WEBHOOK_DEPLOY_SECRET_NEXT='\${webhook_deploy_secret_next}'" "$CLOUD_INIT"
check "bootstrap substitutes the next-secret jsonencode placeholder" \
  grep -q 'jsonencode(webhook_deploy_secret_next)' "$BOOTSTRAP"
check "server.tf shape-gates both webhook HMAC variables without echoing them" \
  grep -q 'webhook_hmac_next_shape_ok' "$SERVER"

if render_and_grade dual >/dev/null 2>&1; then
  pass "non-empty next renders valid JSON with both HMAC arms on all 14 hooks"
else
  fail "non-empty next renders valid JSON with both HMAC arms on all 14 hooks"
fi
if render_and_grade empty >/dev/null 2>&1; then
  pass "empty next renders valid JSON with one one-arm HMAC or rule on all 14 hooks"
else
  fail "empty next renders valid JSON with one one-arm HMAC or rule on all 14 hooks"
fi

echo "passed=$PASS failed=$FAIL"
[[ "$FAIL" -eq 0 ]]
