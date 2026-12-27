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
WORK="$(mktemp -d -t webhook-dual-secret-render.XXXXXXXX)"
trap 'rm -rf "$WORK"' EXIT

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
primary = "a" * 128
next_secret = "b" * 128 if mode == "dual" else ""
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
# The population is the template's own hook list, never a hand count (#13382 review:
# a hook merged in from main stayed single-arm while a hard-coded 14 hid the cause).
expected = sum(1 for line in src.splitlines() if line.startswith('    "id": '))
if expected == 0 or len(hooks) != expected:
    raise SystemExit(f"expected {expected} hooks (one per template id), got {len(hooks)}")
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

bootstrap_render_and_grade() {
  local mode="$1" tmp renderer src dst primary next_secret rc=0
  tmp="$(mktemp -d "$WORK/bootstrap-render.XXXXXXXX")"
  renderer="$tmp/renderer.py"
  src="$tmp/hooks.json.tmpl"
  dst="$tmp/hooks.json"
  cp "$HOOKS" "$src"
  # Execute the exact Python heredoc the fresh-host bootstrap runs, extracted at
  # its one anchored invocation site. The contract above grades the template;
  # this arm makes a parser mutation in production observable rather than
  # re-declaring the parser here.
  python3 - "$BOOTSTRAP" "$renderer" <<'PYEXTRACT' || rc=1
import sys
lines = open(sys.argv[1]).read().splitlines(keepends=True)
start = 'python3 - "$SEED/hooks.json.tmpl" /etc/webhook/hooks.json <<\'PYEOF\''
starts = [i for i, line in enumerate(lines) if line.rstrip("\n") == start]
if len(starts) != 1:
    raise SystemExit(1)
end = starts[0] + 1
while end < len(lines) and lines[end].rstrip("\n") != "PYEOF":
    end += 1
if end == len(lines):
    raise SystemExit(1)
body = "".join(lines[starts[0] + 1:end])
if "active = False" not in body:
    raise SystemExit(1)
open(sys.argv[2], "w").write(body)
PYEXTRACT
  primary="$(printf 'a%.0s' {1..128})"
  next_secret=""
  [[ "$mode" == dual ]] && next_secret="$(printf 'b%.0s' {1..128})"
  if [[ "$rc" -eq 0 ]]; then
    WEBHOOK_DEPLOY_SECRET="$primary" \
      python3 "$renderer" "$src" "$dst" >/dev/null 2>&1 || rc=1
  fi
  if [[ "$rc" -eq 0 ]]; then
    python3 - "$dst" "$mode" "$src" <<'PYGRADE' || rc=1
import json, sys
hooks = json.loads(open(sys.argv[1]).read())
expected = sum(1 for line in open(sys.argv[3]) if line.startswith('    "id": '))
primary = "a" * 128
next_secret = "b" * 128 if sys.argv[2] == "dual" else ""
want = [primary] + ([next_secret] if next_secret else [])
if expected == 0 or len(hooks) != expected:
    raise SystemExit(1)
for hook in hooks:
    arms = hook.get("trigger-rule", {}).get("or", [])
    secrets = []
    for arm in arms:
        match = arm.get("match", {}) if isinstance(arm, dict) else {}
        if match.get("type") == "payload-hmac-sha256":
            secrets.append(match.get("secret"))
    if secrets != want:
        raise SystemExit(1)
PYGRADE
  fi
  rm -rf "$tmp"
  return "$rc"
}

echo "webhook dual-secret render contract"

check "variables.tf declares sensitive webhook_deploy_secret_next" \
  grep -q '^variable "webhook_deploy_secret_next"' "$VARIABLES"
check "server.tf passes the next secret into the delivered hooks render" \
  grep -q 'webhook_deploy_secret_next = var.webhook_deploy_secret_next' "$SERVER"
check "server.tf has keyless dual and empty hooks renders" \
  bash -c 'grep -q "hooks_json_keyless = templatefile" "$1" && grep -q "hooks_json_keyless_empty = templatefile" "$1" && test "$(grep -cx "    local.hooks_json_keyless_empty," "$1")" -eq 3 && test "$(grep -cx "    local.hooks_json_keyless," "$1")" -eq 3' _ "$SERVER"
check "deploy triggers share one committed webhook_secret_generation scalar across all three delivery resources" \
  python3 - "$SERVER" <<'PYGEN'
import re, sys
src = open(sys.argv[1]).read()
assign = re.findall(r'^  webhook_secret_generation = "(\d+)"$', src, re.M)
refs = re.findall(r'"webhook_secret_generation=\$\{local\.webhook_secret_generation\}"', src)
if len(assign) != 1 or len(refs) != 3:
    raise SystemExit(1)
PYGEN
check "cloud-init keeps the rotation next secret out of birth-frozen user_data" \
  bash -c '! grep -q "WEBHOOK_DEPLOY_SECRET_NEXT" "$1" && ! grep -q "webhook_deploy_secret_next" "$1"' _ "$CLOUD_INIT"
check "bootstrap renders only the empty-next birth shape" \
  grep -q 'active = False' "$BOOTSTRAP"
check "server.tf shape-gates both webhook HMAC variables without echoing them" \
  grep -q 'webhook_hmac_next_shape_ok' "$SERVER"

if out="$(render_and_grade dual 2>&1)"; then
  pass "non-empty next renders valid JSON with both HMAC arms on every hook"
else
  fail "non-empty next renders valid JSON with both HMAC arms on every hook (${out##*$'\n'})"
fi
if out="$(render_and_grade empty 2>&1)"; then
  pass "empty next renders valid JSON with one one-arm HMAC or rule on every hook"
else
  fail "empty next renders valid JSON with one one-arm HMAC or rule on every hook (${out##*$'\n'})"
fi
if bootstrap_render_and_grade empty >/dev/null 2>&1; then
  pass "the production bootstrap renderer emits one primary arm in empty mode"
else
  fail "the production bootstrap renderer emits one primary arm in empty mode"
fi

echo "passed=$PASS failed=$FAIL"
[[ "$FAIL" -eq 0 ]]
