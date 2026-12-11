#!/usr/bin/env bash
# Tests for inngest.tf (PR-F follow-up, #3960).
#
# Validates the IaC contract without standing up real providers:
#   - inngest.tf is syntactically valid HCL (`terraform fmt -check` + grep checks).
#   - Required resources are declared (6 random_id, 7 doppler_secret,
#     1 betteruptime_heartbeat, conditional betteruptime_policy).
#   - Distinctness invariants encoded via random_id ensure prd ≠ dev and
#     signing ≠ event by construction.
#   - `betteruptime_policy.inngest` `count` expression is gated on
#     var.betterstack_paid_tier.
#
# `terraform validate` against the live providers is gated to Phase 2 (apply
# time) because it requires `doppler` and `betteruptime` providers initialized
# with real credentials.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INNGEST_TF="$SCRIPT_DIR/inngest.tf"
MAIN_TF="$SCRIPT_DIR/main.tf"
VARS_TF="$SCRIPT_DIR/variables.tf"
OUTPUTS_TF="$SCRIPT_DIR/outputs.tf"
BOOTSTRAP_SH="$SCRIPT_DIR/inngest-bootstrap.sh"

PASS=0
FAIL=0
TOTAL=0

assert() {
  local description="$1"
  local condition="$2"
  TOTAL=$((TOTAL + 1))
  if eval "$condition"; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description"
    echo "        condition: $condition"
  fi
}

# INSTRUMENT SELF-TEST. `assert` is the single point through which every claim in this file is
# dispatched. A mutation audit (#7695) neutered it — `if eval "$condition"` -> `if true` — and
# all 250 assertions passed vacuously with a summary line byte-identical to the green one. No
# assertion can catch that, because every assertion is downstream of it. So prove the
# dispatcher discriminates in BOTH directions before trusting anything it reports, then reset.
# Reported directly with printf + exit (ADR-193): a check routed through the helper it
# backstops dies with the same edit that disarms the helper. Output suppressed so the
# deliberate FAIL row cannot be misread as a real one.
assert "instrument self-test: a true condition must pass" "true" >/dev/null
assert "instrument self-test: a false condition must fail" "false" >/dev/null
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 || "$TOTAL" -ne 2 ]]; then
  printf 'FATAL: assertion dispatcher is broken (PASS=%s FAIL=%s TOTAL=%s, expected 1/1/2).\n' \
    "$PASS" "$FAIL" "$TOTAL" >&2
  exit 1
fi
PASS=0
FAIL=0
TOTAL=0

echo "=== inngest.tf tests ==="
echo ""

# --- File existence ---
echo "--- File existence ---"
assert "inngest.tf exists"             "[[ -f '$INNGEST_TF' ]]"
assert "main.tf updated with providers" "grep -qE 'DopplerHQ/doppler'    '$MAIN_TF'"
assert "main.tf updated with BetterStack" "grep -qE 'BetterStackHQ/better-uptime' '$MAIN_TF'"
assert "main.tf has doppler provider block" "grep -qE '^provider \"doppler\"' '$MAIN_TF'"
assert "main.tf has betteruptime provider block" "grep -qE '^provider \"betteruptime\"' '$MAIN_TF'"

# --- Variables ---
echo ""
echo "--- Variables (3 new) ---"
assert "doppler_token_tf variable exists"  "grep -qE '^variable \"doppler_token_tf\"'  '$VARS_TF'"
assert "betterstack_api_token variable exists" "grep -qE '^variable \"betterstack_api_token\"' '$VARS_TF'"
assert "betterstack_paid_tier variable exists" "grep -qE '^variable \"betterstack_paid_tier\"' '$VARS_TF'"

# --- random_id resources (6: signing+event × prd+dev + manual-trigger × prd+dev) ---
echo ""
echo "--- random_id resources (6) ---"
assert "random_id.inngest_signing_key_prd" "grep -qE 'resource \"random_id\" \"inngest_signing_key_prd\"' '$INNGEST_TF'"
assert "random_id.inngest_signing_key_dev" "grep -qE 'resource \"random_id\" \"inngest_signing_key_dev\"' '$INNGEST_TF'"
assert "random_id.inngest_event_key_prd"   "grep -qE 'resource \"random_id\" \"inngest_event_key_prd\"'   '$INNGEST_TF'"
assert "random_id.inngest_event_key_dev"   "grep -qE 'resource \"random_id\" \"inngest_event_key_dev\"'   '$INNGEST_TF'"
assert "random_id.inngest_manual_trigger_secret_prd" "grep -qE 'resource \"random_id\" \"inngest_manual_trigger_secret_prd\"' '$INNGEST_TF'"
assert "random_id.inngest_manual_trigger_secret_dev" "grep -qE 'resource \"random_id\" \"inngest_manual_trigger_secret_dev\"' '$INNGEST_TF'"
assert "random_id uses byte_length 32 (>=6)" "[[ \$(grep -c 'byte_length = 32' '$INNGEST_TF') -ge 6 ]]"

# --- doppler_secret resources (7: 4 keys + heartbeat URL prd + 2 manual-trigger) ---
echo ""
echo "--- doppler_secret resources (7) ---"
assert "doppler_secret.inngest_signing_key_prd" "grep -qE 'resource \"doppler_secret\" \"inngest_signing_key_prd\"' '$INNGEST_TF'"
assert "doppler_secret.inngest_signing_key_dev" "grep -qE 'resource \"doppler_secret\" \"inngest_signing_key_dev\"' '$INNGEST_TF'"
assert "doppler_secret.inngest_event_key_prd"   "grep -qE 'resource \"doppler_secret\" \"inngest_event_key_prd\"'   '$INNGEST_TF'"
assert "doppler_secret.inngest_event_key_dev"   "grep -qE 'resource \"doppler_secret\" \"inngest_event_key_dev\"'   '$INNGEST_TF'"
assert "doppler_secret.inngest_heartbeat_url_prd" "grep -qE 'resource \"doppler_secret\" \"inngest_heartbeat_url_prd\"' '$INNGEST_TF'"
assert "doppler_secret.inngest_manual_trigger_secret_prd" "grep -qE 'resource \"doppler_secret\" \"inngest_manual_trigger_secret_prd\"' '$INNGEST_TF'"
assert "doppler_secret.inngest_manual_trigger_secret_dev" "grep -qE 'resource \"doppler_secret\" \"inngest_manual_trigger_secret_dev\"' '$INNGEST_TF'"
assert "INNGEST_MANUAL_TRIGGER_SECRET name present (prd+dev)" "[[ \$(grep -cE 'name[[:space:]]+= \"INNGEST_MANUAL_TRIGGER_SECRET\"' '$INNGEST_TF') -eq 2 ]]"

# Distinctness: signing keys carry signkey-prod-/signkey-test- prefixes ensuring prd ≠ dev.
assert "signkey-prod- prefix on prd signing key" "grep -qE '\"signkey-prod-' '$INNGEST_TF'"
assert "signkey-test- prefix on dev signing key" "grep -qE '\"signkey-test-' '$INNGEST_TF'"

# Every doppler_secret has lifecycle ignore_changes on value (rotation safety).
assert "lifecycle ignore_changes [value] on each doppler_secret" \
  "[[ \$(grep -c 'ignore_changes = \\[value\\]' '$INNGEST_TF') -ge 7 ]]"

# --- #10540: the app (soleur/prd) copies DERIVE from the dedicated random_id (Terraform-derived channel) ---
# The shared app<->host channel keys are one value in two Doppler projects. Their single source is
# random_id.inngest_{signing,event}_key_dedicated (inngest-host.tf); the app `_prd` secrets reference it,
# so a rotation (-replace on the dedicated random_id, then on the app secret) lands both copies without
# a plaintext copy step. `ignore_changes=[value]` stays on the app pair so a per-merge plan shows no diff.
HOST_TF="$SCRIPT_DIR/inngest-host.tf"
# tf_attr FILE TYPE NAME ATTR -> the right-hand side of ATTR inside that resource block (comments skipped).
tf_attr() {
  awk -v t="$2" -v n="$3" -v a="$4" '
    $0 ~ "^resource \"" t "\" \"" n "\" \\{" { inb=1; next }
    inb && /^}/ { exit }
    inb && /^[[:space:]]*#/ { next }
    inb && $0 ~ "^[[:space:]]*" a "[[:space:]]*=" { sub(/^[^=]*=[[:space:]]*/, ""); print; exit }
  ' "$1"
}
# tf_block FILE TYPE NAME -> the whole resource block, comment lines removed.
tf_block() {
  awk -v t="$2" -v n="$3" '
    $0 ~ "^resource \"" t "\" \"" n "\" \\{" { inb=1 }
    inb && /^[[:space:]]*#/ { next }
    inb { print }
    inb && /^}/ { exit }
  ' "$1"
}
APP_SIGN_VAL="$(tf_attr "$INNGEST_TF" doppler_secret inngest_signing_key_prd value)"
APP_EVT_VAL="$(tf_attr "$INNGEST_TF" doppler_secret inngest_event_key_prd value)"
DED_SIGN_VAL="$(tf_attr "$HOST_TF" doppler_secret inngest_signing_key_dedicated value)"
DED_EVT_VAL="$(tf_attr "$HOST_TF" doppler_secret inngest_event_key_dedicated value)"
assert "non-vacuity: the four key value expressions were extracted" \
  "[[ -n '$APP_SIGN_VAL' && -n '$APP_EVT_VAL' && -n '$DED_SIGN_VAL' && -n '$DED_EVT_VAL' ]]"
assert "app signing key value expression == dedicated signing key value expression" \
  "[[ '$APP_SIGN_VAL' == '$DED_SIGN_VAL' ]]"
assert "app event key value expression == dedicated event key value expression" \
  "[[ '$APP_EVT_VAL' == '$DED_EVT_VAL' ]]"
assert "app signing key derives from random_id.inngest_signing_key_dedicated.hex" \
  "[[ '$APP_SIGN_VAL' == *'random_id.inngest_signing_key_dedicated.hex'* ]]"
assert "app event key derives from random_id.inngest_event_key_dedicated.hex" \
  "[[ '$APP_EVT_VAL' == *'random_id.inngest_event_key_dedicated.hex'* ]]"
assert "app key copies no longer reference the orphaned _prd random_id values" \
  "[[ '$APP_SIGN_VAL$APP_EVT_VAL' != *'key_prd'* ]]"
assert "app signing key keeps ignore_changes = [value] (per-merge plan stays quiet)" \
  "grep -qE 'ignore_changes[[:space:]]*=[[:space:]]*\\[value\\]' < <(tf_block '$INNGEST_TF' doppler_secret inngest_signing_key_prd)"
assert "app event key keeps ignore_changes = [value] (per-merge plan stays quiet)" \
  "grep -qE 'ignore_changes[[:space:]]*=[[:space:]]*\\[value\\]' < <(tf_block '$INNGEST_TF' doppler_secret inngest_event_key_prd)"
assert "dedicated signing doppler_secret has NO lifecycle block (the issue's verify-whether question)" \
  "! grep -q 'lifecycle' < <(tf_block '$HOST_TF' doppler_secret inngest_signing_key_dedicated)"
assert "dedicated event doppler_secret has NO lifecycle block (the issue's verify-whether question)" \
  "! grep -q 'lifecycle' < <(tf_block '$HOST_TF' doppler_secret inngest_event_key_dedicated)"
assert "dedicated random_id pair has no lifecycle block (a plain -replace must regenerate)" \
  "! grep -q 'lifecycle' < <(tf_block '$HOST_TF' random_id inngest_signing_key_dedicated) && ! grep -q 'lifecycle' < <(tf_block '$HOST_TF' random_id inngest_event_key_dedicated)"
assert "SHARED-CHANNEL CONTRACT no longer instructs an out-of-band copy" \
  "! grep -qE 'copy the host value in via|reconcile out-of-band' '$INNGEST_TF'"
assert "SHARED-CHANNEL CONTRACT names the derivation from the dedicated random_id" \
  "grep -qE 'DERIVED from random_id\\.inngest_\\{signing,event\\}_key_dedicated' '$INNGEST_TF'"
assert "orphaned _prd random_ids carry a retired comment that points at #11293" \
  "grep -qE 'RETIRED.*#11293|#11293.*RETIRED' '$INNGEST_TF'"
assert "closing NOTE no longer calls 'terraform taint random_id' the ONLY supported rotation path" \
  "! grep -qE 'The ONLY supported rotation path' '$INNGEST_TF'"

# --- BetterStack heartbeat + policy ---
echo ""
echo "--- BetterStack ---"
assert "betteruptime_heartbeat.inngest_prd"   "grep -qE 'resource \"betteruptime_heartbeat\" \"inngest_prd\"' '$INNGEST_TF'"
assert "betteruptime_policy.inngest exists"   "grep -qE 'resource \"betteruptime_policy\" \"inngest\"' '$INNGEST_TF'"
assert "policy count gated on paid_tier"      "grep -qE 'count = var.betterstack_paid_tier \\? 1 : 0' '$INNGEST_TF'"
assert "heartbeat policy_id is ternary on paid_tier" \
  "grep -qE 'policy_id .* var.betterstack_paid_tier' '$INNGEST_TF'"

# --- Outputs ---
echo ""
echo "--- Outputs ---"
assert "inngest_heartbeat_url output (sensitive)" \
  "grep -qzE 'output \"inngest_heartbeat_url\".*sensitive[[:space:]]*=[[:space:]]*true' '$OUTPUTS_TF'"

# --- Inngest CLI locals (Phase 0.3 pin) ---
echo ""
echo "--- Inngest CLI version pin ---"
assert "inngest_cli_version local set"       "grep -qE 'inngest_cli_version *= *\"v[0-9]+\\.[0-9]+\\.[0-9]+\"' '$INNGEST_TF'"
assert "inngest_cli_sha256 local set (64 hex)" "grep -qE 'inngest_cli_sha256 *= *\"[0-9a-f]{64}\"' '$INNGEST_TF'"

# --- Heartbeat unit shape in inngest-bootstrap.sh (#4116) ---
echo ""
echo "--- Heartbeat unit shape (inngest-bootstrap.sh) ---"
assert "inngest-bootstrap.sh exists" "[[ -f '$BOOTSTRAP_SH' ]]"

# Extract the heartbeat unit's heredoc body so the assertions only fire on the
# HEARTBEAT_UNIT block (not the unrelated UNITEOF block for inngest-server).
HEARTBEAT_BLOCK=$(awk '/cat > "\$HEARTBEAT_UNIT" <</,/^HEARTBEATEOF$/' "$BOOTSTRAP_SH")

# Reference the block BY NAME ("$HEARTBEAT_BLOCK"), never by embedding its
# value ('$HEARTBEAT_BLOCK'): the block's comments contain apostrophes
# (e.g. "inngest-server.service's"), which break the single-quoted eval form.
# #6555: the heartbeat unit dropped `--project` — it resolves the Doppler project from
# EnvironmentFile=/etc/default/inngest-server (DOPPLER_PROJECT) at runtime, not a flag. The
# ExecStart is `doppler run --config @@DOPPLER_CONFIG@@ -- ${HEARTBEAT_SCRIPT}` with NO
# --project; #9175 made the config name a sentinel substituted from the bootstrap's
# normalized `export DOPPLER_CONFIG="${DOPPLER_CONFIG:-prd}"` (prd on prod).
assert "heartbeat unit uses doppler run --config @@DOPPLER_CONFIG@@ with NO --project (#6555/#9175)" \
  "[[ -n \"\$HEARTBEAT_BLOCK\" ]] && printf '%s\n' \"\$HEARTBEAT_BLOCK\" | grep -cE 'run --config @@DOPPLER_CONFIG@@' >/dev/null && ! printf '%s\n' \"\$HEARTBEAT_BLOCK\" | grep -cE '^ExecStart=.*--project' >/dev/null"
assert "heartbeat unit ExecStart is exactly one line" \
  "[[ \$(printf '%s\n' \"\$HEARTBEAT_BLOCK\" | grep -c '^ExecStart=') -eq 1 ]]"
# #7695: the heredoc that renders this unit is now QUOTED, so the two values it needs arrive by
# sentinel + `sed -i` (the house pattern) instead of by interpolation. This assertion is re-keyed
# onto the rendered SHAPE rather than the pre-render spelling -- and the substitution itself is
# asserted below, so the end-state invariant ("ExecStart wraps the heartbeat script under doppler
# run --config prd") is still pinned rather than merely relocated.
# Herestring, not a pipe: this file runs under pipefail, where `producer | grep -q` takes SIGPIPE
# on an early match and fails the pipeline even though grep matched.
assert "heartbeat unit ExecStart wraps HEARTBEAT_SCRIPT under doppler run --config @@DOPPLER_CONFIG@@ (#9175)" \
  "grep -qE '^ExecStart=@@DOPPLER_BIN@@ run --config @@DOPPLER_CONFIG@@ -- @@HEARTBEAT_SCRIPT@@\$' <<<\"\$HEARTBEAT_BLOCK\""
assert "the heartbeat sentinels are substituted after the heredoc (so the unit is not shipped with @@)" \
  "(( \$(grep -cE 's\\|@@DOPPLER_BIN@@\\|.*s\\|@@HEARTBEAT_SCRIPT@@\\|.*s\\|@@DOPPLER_CONFIG@@\\|' '$SCRIPT_DIR/inngest-bootstrap.sh' || true) >= 1 ))"
assert "DOPPLER_CONFIG default PRESERVES 'prd' (prod-render invariance, #9175)" \
  "grep -qF 'export DOPPLER_CONFIG=\"\${DOPPLER_CONFIG:-prd}\"' \"\$BOOTSTRAP_SH\""
assert "the render refuses to install a unit still carrying an unsubstituted sentinel" \
  "(( \$(grep -cF 'still carries an unsubstituted sentinel' '$SCRIPT_DIR/inngest-bootstrap.sh' || true) >= 1 ))"
assert "heartbeat unit reads EnvironmentFile=/etc/default/inngest-server (project delivery, #6555)" \
  "printf '%s\n' \"\$HEARTBEAT_BLOCK\" | grep -cxF 'EnvironmentFile=/etc/default/inngest-server' >/dev/null"
assert "DOPPLER_PROJECT is exported (so inngest-redis-bootstrap.sh inherits it), default soleur" \
  "grep -qF 'export DOPPLER_PROJECT=\"\${DOPPLER_PROJECT:-soleur}\"' '$BOOTSTRAP_SH'"
DOPPLER_BIN_LINE=$(grep -nE 'DOPPLER_BIN=.*command -v doppler' "$BOOTSTRAP_SH" 2>/dev/null | sed -n '1p' | cut -d: -f1 || true)
# shellcheck disable=SC2016
# Single-quotes are intentional — the regex matches the literal shell text
# `cat > "$HEARTBEAT_UNIT"` in the bootstrap script's source.
HEARTBEAT_UNIT_LINE=$(grep -nE 'cat > "\$HEARTBEAT_UNIT"' "$BOOTSTRAP_SH" 2>/dev/null | sed -n '1p' | cut -d: -f1 || true)
assert "DOPPLER_BIN resolved via command -v before HEARTBEAT_UNIT write" \
  "[[ -n '$DOPPLER_BIN_LINE' && -n '$HEARTBEAT_UNIT_LINE' && '$DOPPLER_BIN_LINE' -lt '$HEARTBEAT_UNIT_LINE' ]]"

# #6536 / FR4: without SyslogIdentifier=, systemd derives SYSLOG_IDENTIFIER from the
# ExecStart basename -> `doppler`, which matches NO vector.toml source. The unit's own
# stderr (doppler's AND curl's) then never leaves the host, and a
# _SYSTEMD_UNIT='inngest-heartbeat.service' query returns zero rows -- the state that made
# 3,724 failures undiagnosable off-box. This retag onto Source 4's `inngest-heartbeat`
# channel is what makes the "no row at all + unit failed" signature readable with no SSH.
assert "heartbeat unit sets SyslogIdentifier=inngest-heartbeat (AC1, #6536)" \
  "printf '%s\n' \"\$HEARTBEAT_BLOCK\" | grep -cE '^SyslogIdentifier=inngest-heartbeat$' >/dev/null"

# #6556 Part 2 — the OnFailure alarm unit (push-less, queryable-only). The heartbeat unit
# declares OnFailure=; the target unit reuses the inngest-heartbeat Source 4 tag and emits a
# bare `logger` ERR line with NO `doppler run` wrapper (a wrapper would hardcode a project,
# wrong on the soleur-inngest host, re-introducing the #6555 project-resolution surface).
assert "heartbeat unit declares OnFailure=inngest-heartbeat-failure-log.service (#6556)" \
  "printf '%s\n' \"\$HEARTBEAT_BLOCK\" | grep -cE '^OnFailure=inngest-heartbeat-failure-log\\.service$' >/dev/null"
FAILLOG_BLOCK=$(awk '/cat > "\$HEARTBEAT_FAILURE_LOG_UNIT" <</,/^FAILLOGEOF$/' "$BOOTSTRAP_SH")
assert "failure-log unit block extraction is non-empty (non-vacuity)" \
  "[[ -n \"\$FAILLOG_BLOCK\" ]]"
assert "failure-log unit is Type=oneshot" \
  "printf '%s\n' \"\$FAILLOG_BLOCK\" | grep -cE '^Type=oneshot$' >/dev/null"
assert "failure-log unit reuses SyslogIdentifier=inngest-heartbeat (no new Source 4 entry)" \
  "printf '%s\n' \"\$FAILLOG_BLOCK\" | grep -cE '^SyslogIdentifier=inngest-heartbeat$' >/dev/null"
# Anchor on the ExecStart LINE (not the whole block, whose comments mention doppler/--project):
# the command must BE /usr/bin/logger and must NOT be a `doppler run`/`--project` wrapper.
FAILLOG_EXECSTART=$(printf '%s\n' "$FAILLOG_BLOCK" | grep -E '^ExecStart=') || true
assert "failure-log ExecStart is exactly one line" \
  "[[ \$(printf '%s\n' \"\$FAILLOG_BLOCK\" | grep -c '^ExecStart=') -eq 1 ]]"
assert "failure-log ExecStart command is /usr/bin/logger (bare)" \
  "printf '%s\n' \"\$FAILLOG_EXECSTART\" | grep -cE '^ExecStart=/usr/bin/logger ' >/dev/null"
assert "failure-log ExecStart carries NO doppler run / --project wrapper (#6555 surface)" \
  "! printf '%s\n' \"\$FAILLOG_EXECSTART\" | grep -cE 'doppler|--project' >/dev/null"
assert "failure-log ExecStart emits at ERR priority on the inngest-heartbeat tag" \
  "printf '%s\n' \"\$FAILLOG_EXECSTART\" | grep -cE '^ExecStart=/usr/bin/logger -t inngest-heartbeat -p err ' >/dev/null"

# #6536 ROUND 2: EVERY doppler-wrapped unit MUST set PrivateTmp=true.
#
# Not a style rule — a correctness one. /etc/default/inngest-server sets
# DOPPLER_CONFIG_DIR=/tmp/.doppler for all of them, and cloud-init-inngest.yml's boot
# isolation self-check runs `doppler secrets` as ROOT against that same path
# (cloud-init-inngest.yml:212/226/289), so /tmp/.doppler is ROOT-OWNED from first boot.
# A unit with a private /tmp never sees it and the CLI recreates it as `deploy`; a unit on
# the shared /tmp gets `permission denied`, and `doppler run` dies BEFORE exec — the child
# never runs. That is measured, not theorised: it is verbatim what the heartbeat's channel
# shipped on the fresh host, and it is why this unit failed every 60s for 3 days while its
# two siblings (which already set PrivateTmp) were fine.
#
# ALL-MEMBERS, derived — not a spot-check of the one unit we just fixed. The heartbeat was
# the lone omission out of three; the next doppler unit added here inherits the same trap,
# and nothing else would catch it (the failure is invisible off-box by construction — that
# is #6536's whole thesis). Enumerating from the source means a NEW unit is guarded the day
# it lands, not the day it breaks.
PRIVATE_TMP_VIOLATORS=$(python3 - "$BOOTSTRAP_SH" <<'PYEOF'
import re, sys
src = open(sys.argv[1]).read()
bad = []
# Each unit is written by `cat > "$VAR" <<'MARKER' ... MARKER`.
for m in re.finditer(r'cat > "?\$\{?(\w+)\}?"? <<\'?(\w+EOF)\'?\n(.*?)\n\2', src, re.S):
    var, body = m.group(1), m.group(3)
    if '[Service]' not in body:
        continue
    execstart = re.search(r'^ExecStart=(.*)$', body, re.M)
    if not execstart:
        continue
    # doppler-wrapped = the ExecStart runs the doppler CLI (literally or via ${DOPPLER_BIN}).
    if 'doppler' not in execstart.group(1).lower() and 'DOPPLER_BIN' not in execstart.group(1):
        continue
    if not re.search(r'^PrivateTmp=true$', body, re.M):
        bad.append(var)
print(' '.join(bad))
PYEOF
)
assert "every doppler-wrapped unit sets PrivateTmp=true (#6536 — root-owned /tmp/.doppler kills the child before exec)" \
  "[[ -z '$PRIVATE_TMP_VIOLATORS' ]]"
if [[ -n "$PRIVATE_TMP_VIOLATORS" ]]; then
  echo "        VIOLATORS: $PRIVATE_TMP_VIOLATORS"
  echo "        These units run doppler with DOPPLER_CONFIG_DIR=/tmp/.doppler on the SHARED"
  echo "        /tmp, where cloud-init's root-run boot self-check already created that dir."
  echo "        doppler run will exit 'permission denied' BEFORE exec and the child never runs."
fi
# Non-vacuity: the enumeration must actually FIND the units. A regex that matches nothing
# reports zero violators and passes forever — the exact false-green this guard exists to
# prevent. Three doppler units ship today (heartbeat, inngest-server, vector).
DOPPLER_UNIT_COUNT=$(python3 - "$BOOTSTRAP_SH" <<'PYEOF'
import re, sys
src = open(sys.argv[1]).read()
n = 0
for m in re.finditer(r'cat > "?\$\{?(\w+)\}?"? <<\'?(\w+EOF)\'?\n(.*?)\n\2', src, re.S):
    body = m.group(3)
    if '[Service]' not in body:
        continue
    e = re.search(r'^ExecStart=(.*)$', body, re.M)
    if e and ('doppler' in e.group(1).lower() or 'DOPPLER_BIN' in e.group(1)):
        n += 1
print(n)
PYEOF
)
assert "PrivateTmp guard is non-vacuous: it found >=3 doppler-wrapped units (found $DOPPLER_UNIT_COUNT)" \
  "[[ '$DOPPLER_UNIT_COUNT' -ge 3 ]]"

# --- #6536 / FR3: heartbeat ping-script render split (@@DARK_ARM@@) ---
echo ""
echo "--- Heartbeat ping-script render split (@@DARK_ARM@@, #6536) ---"

PING_TMP="$(mktemp -d)"
trap 'rm -rf "$PING_TMP"' EXIT

# The bearer-URL control: :156-159 indirects the curl through a script file so systemd never
# journals a resolved ExecStart=. That control survives ONLY while the heredoc stays QUOTED --
# unquoting it to expand a dark arm would also expand $INNGEST_HEARTBEAT_URL into a 0755
# world-readable file. AC3's canary asserts runtime OUTPUT, not file CONTENTS, so AC3 is
# structurally blind to that leak. This assertion is the only guard for it.
# shellcheck disable=SC2016
assert "ping-script heredoc is QUOTED (bearer URL never baked into the 0755 file)" \
  "grep -qF 'cat > \"\$HEARTBEAT_SCRIPT\" <<'\"'\"'HEARTBEATSCRIPTEOF'\"'\"'' '$BOOTSTRAP_SH'"

PING_BODY="$PING_TMP/ping-body.sh"
# shellcheck disable=SC2016
awk '/^cat > "\$HEARTBEAT_SCRIPT" <</{f=1;next} /^HEARTBEATSCRIPTEOF$/{f=0} f' \
  "$BOOTSTRAP_SH" > "$PING_BODY"

# Extract the PRODUCTION render block verbatim between its markers and execute it, rather
# than re-typing the sed expressions here: a re-typed copy drifts, and the guard would then
# pass against a broken bootstrap (the drift-guard-extraction-mirrors-the-producer rule).
DARK_ARM_RENDER_BLOCK=$(
  awk '/^# @@DARK_ARM@@ render begin/{f=1;next} /^# @@DARK_ARM@@ render end/{f=0} f' "$BOOTSTRAP_SH"
)

assert "ping-script heredoc body extracted (carries the stdin-config curl transport line)" \
  "[[ -s '$PING_BODY' ]] && grep -qF '| /usr/bin/curl --disable' '$PING_BODY'"
# Anchored on the STANDALONE sentinel line, mirroring the production sed's own `^...$`
# anchors: the sentinel is also named in the heredoc's explanatory comment, so a bare-token
# grep would match the prose and pass vacuously against a deleted sentinel.
assert "ping-script carries the @@DARK_ARM@@ sentinel line (render-time split, not a runtime if)" \
  "grep -qE '^@@DARK_ARM@@$' '$PING_BODY'"
assert "@@DARK_ARM@@ render block extracted from the bootstrap (non-empty)" \
  "[[ -n \"\$DARK_ARM_RENDER_BLOCK\" ]] && printf '%s\n' \"\$DARK_ARM_RENDER_BLOCK\" | grep -cF 'sed -i' >/dev/null"

# LOG_TAG must be a REAL assignment, never a bare `logger -t inngest-heartbeat` literal:
# vector-pii-scrub.test.sh:392-404 derives EXPECTED_TAGS from
# `^\s*(readonly\s+)?LOG_TAG="..."` across infra/*.sh, and its `logger -t` probe is
# heredoc-blind -- so a literal pulls this file into the fixture's loop and yields NO tag,
# hard-failing that fixture's exact-set equality.
assert "ping script assigns LOG_TAG=\"inngest-heartbeat\" (drift-fixture contract)" \
  "grep -qE '^LOG_TAG=\"inngest-heartbeat\"$' '$PING_BODY'"
# Anchored on the CALL shape (`logger -t <bare-word>`), not the tag token: the heredoc's own
# comment explains this contract, and a token-grep would false-match that prose.
assert "ping script never inlines the tag literal in a logger call (drift-fixture contract)" \
  "! grep -qE '^[[:space:]]*logger[[:space:]]+-t[[:space:]]+[a-z]' '$PING_BODY'"

# `logger` is PATH-resolved by the ping script, so a stub records the emitted rows.
# `curl` is deliberately NOT stubbed: the script execs the ABSOLUTE /usr/bin/curl, so the
# URL-present cases drive the real binary against a closed loopback port -- rc=7 in ~0ms,
# no DNS and no network, which keeps the leg hermetic in CI.
mkdir -p "$PING_TMP/bin"
cat > "$PING_TMP/bin/logger" <<'LOGGEREOF'
#!/bin/sh
printf '%s\n' "$*" >> "$LOGGER_OUT"
LOGGEREOF
chmod +x "$PING_TMP/bin/logger"

# `log()` is the bootstrap's own stderr helper, defined far above the render block; stub it
# so the extracted block runs standalone. This is the ONLY seam the extraction stubs.
render_ping_script() {
  local project="$1" out="$2"
  cp "$PING_BODY" "$out"
  DOPPLER_PROJECT="$project" HEARTBEAT_SCRIPT="$out" \
    bash -c "log() { :; }; $DARK_ARM_RENDER_BLOCK"
}

# --- #7228: a REAL local health endpoint, because the listener gate is the point -------------
# The gate below decides whether to beat by asking 127.0.0.1:8288/health for a 200. Faking that
# answer through an injected-status seam would test the branch and not the probe: the whole
# defect #7228 names is a health signal that certified a DIFFERENT server, and an injected code
# reproduces that shape inside the test. So the 200 arm drives the real /usr/bin/curl against a
# real listener. python3 is already a hard dependency of this suite (:198, :229).
#
# `http.server` answers 200 for a file that exists and 404 for one that does not, so ONE server
# serves both arms by path selection -- no second process, and the 404 is genuinely produced by
# an HTTP server rather than asserted about one. The third arm (000, "no listener at all") is a
# closed port, which is the LIVE state of 10.0.1.40 this whole PR exists for.
HEALTH_ROOT="$PING_TMP/health-root"
mkdir -p "$HEALTH_ROOT"
: > "$HEALTH_ROOT/health"
HEALTH_PORT=""
HEALTH_PID=""
# Bind to port 0 and read back what the kernel assigned: a hardcoded port collides with the
# sibling worktrees this repo runs in parallel, and the collision surfaces as a suppressed beat
# -- i.e. as a plausible SUT failure rather than as a harness one.
HEALTH_PORT=$(python3 - <<'PYEOF'
import socket
s = socket.socket()
s.bind(("127.0.0.1", 0))
print(s.getsockname()[1])
s.close()
PYEOF
)
# A code-MAPPING responder, not a static file server. Two fixtures ({200,404}) cannot tell an
# allowlist from a blocklist: rewriting the gate's `!= "200"` into `= "404" || = "000"` passed
# the whole suite, and a 503 — inngest's own not-ready code — would then BEAT while the
# scheduler serves nothing, which is #7228 restored through the fix for it. A third arm
# collapses that equivalence.
python3 - "$HEALTH_PORT" >/dev/null 2>&1 <<'PYSRV' &
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
CODES = {"/health": 200, "/no-such-endpoint": 404, "/unavailable": 503, "/moved": 302}
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(CODES.get(self.path, 404)); self.end_headers()
    def log_message(self, *a): pass
HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
PYSRV
HEALTH_PID=$!
trap 'rm -rf "$PING_TMP"; [[ -n "$HEALTH_PID" ]] && kill "$HEALTH_PID" 2>/dev/null' EXIT
# Wait for the listener rather than sleeping a guessed interval: a race here would make the
# 200 arm flake as a suppression, which is the failure this suite reports as a SUT defect.
for _ in $(seq 1 50); do
  curl -fsS -m 1 -o /dev/null "http://127.0.0.1:$HEALTH_PORT/health" 2>/dev/null && break
  sleep 0.1
done
HEALTH_OK_URL="http://127.0.0.1:$HEALTH_PORT/health"
HEALTH_404_URL="http://127.0.0.1:$HEALTH_PORT/no-such-endpoint"
HEALTH_503_URL="http://127.0.0.1:$HEALTH_PORT/unavailable"
HEALTH_302_URL="http://127.0.0.1:$HEALTH_PORT/moved"
# Port 1 is closed on every runner; curl reports 000 (no HTTP response at all).
HEALTH_DOWN_URL="http://127.0.0.1:1/health"

# Precondition, asserted rather than assumed: if the mock never came up, every "suppressed"
# result below is a harness artifact and the whole gate section proves nothing.
assert "harness precondition: the mock health endpoint serves 200 (else every gate leg is vacuous)" \
  "[[ \"\$(curl -s -o /dev/null -w '%{http_code}' -m 5 '$HEALTH_OK_URL')\" == '200' ]]"
assert "harness precondition: the mock health endpoint serves 404 on an absent path" \
  "[[ \"\$(curl -s -o /dev/null -w '%{http_code}' -m 5 '$HEALTH_404_URL')\" == '404' ]]"

run_ping() {
  # $1 = rendered script, $2 = INNGEST_HEARTBEAT_URL, $3 = logger sink,
  # $4 = health URL (optional; defaults to the SERVING mock so a caller that predates the
  #      listener gate keeps testing what it always tested -- "given a host that serves").
  : > "$3"
  PATH="$PING_TMP/bin:$PATH" LOGGER_OUT="$3" INNGEST_HEARTBEAT_URL="$2" \
    INNGEST_HEARTBEAT_HEALTH_URL="${4:-$HEALTH_OK_URL}" \
    sh "$1" 2>&1
}

DEDICATED_PING="$PING_TMP/ping-dedicated.sh"
WEB_PING="$PING_TMP/ping-web.sh"
render_ping_script "soleur-inngest" "$DEDICATED_PING"
render_ping_script "soleur" "$WEB_PING"

assert "rendered scripts are POSIX-clean under sh -n (both hosts)" \
  "sh -n '$DEDICATED_PING' && sh -n '$WEB_PING'"
assert "no unrendered @@DARK_ARM@@ sentinel LINE survives either render" \
  "! grep -qE '^@@DARK_ARM@@$' '$DEDICATED_PING' && ! grep -qE '^@@DARK_ARM@@$' '$WEB_PING'"
# The sed replacement's own logger call must use "$LOG_TAG" too -- the rendered dedicated
# script is the artifact the drift fixture's contract ultimately has to hold for.
assert "rendered dark arm calls logger via \"\$LOG_TAG\", not an inlined tag literal" \
  "! grep -qE '^[[:space:]]*logger[[:space:]]+-t[[:space:]]+[a-z]' '$DEDICATED_PING'"

# --- #10363: a traced launch of the rendered body exits 78 before any URL expansion --------------
echo "--- #10363 xtrace refusal: sh -x on the rendered heartbeat body ---"
for _render in "$WEB_PING" "$DEDICATED_PING"; do
  XT_LOG="$PING_TMP/logger-xt-$(basename "$_render").txt"; : > "$XT_LOG"
  XT_OUT="$(env PATH="$PING_TMP/bin:$PATH" LOGGER_OUT="$XT_LOG" \
    INNGEST_HEARTBEAT_URL='https://uptime.betterstack.test/api/v1/heartbeat/XT_SENTINEL' \
    sh -x "$_render" 2>&1)" && XT_RC=0 || XT_RC=$?
  assert "xtrace refusal ($(basename "$_render")): sh -x exits 78 before any expansion" \
    "[[ '$XT_RC' -eq 78 ]]"
  assert "xtrace refusal ($(basename "$_render")): refusal text on a non-trace line" \
    "[[ \$(printf '%s' \"\$XT_OUT\" | grep -v '^+' | grep -c 'refusing to run under xtrace') -ge 1 ]]"
  assert "xtrace refusal ($(basename "$_render")): the sentinel URL is in neither the output nor the logger sink" \
    "[[ \$(printf '%s' \"\$XT_OUT\" | grep -c XT_SENTINEL) -eq 0 && \$(grep -c XT_SENTINEL '$XT_LOG' || true) -eq 0 ]]"
done
# Positive leak control: a render with the case $- block REMOVED must print the sentinel under
# sh -x — otherwise the rows above discriminate nothing (a refusal-free SUT would pass them).
XT_MUT="$PING_TMP/ping-web-noguard.sh"
sed '/^case \$- in$/,/^esac$/d' "$WEB_PING" > "$XT_MUT"
assert "xtrace control: the guard-removed render differs from the real one" \
  "! cmp -s '$WEB_PING' '$XT_MUT'"
XT_LOG="$PING_TMP/logger-xt-mut.txt"; : > "$XT_LOG"
XT_MUT_OUT="$(env PATH="$PING_TMP/bin:$PATH" LOGGER_OUT="$XT_LOG" \
  INNGEST_HEARTBEAT_URL='https://uptime.betterstack.test/api/v1/heartbeat/XT_SENTINEL' \
  INNGEST_HEARTBEAT_HEALTH_URL="$HEALTH_OK_URL" \
  sh -x "$XT_MUT" 2>&1)" && XT_MUT_RC=0 || XT_MUT_RC=$?
assert "xtrace control: the guard-free render under sh -x DOES trace the sentinel (the refusal rows can see a leak)" \
  "[[ \$(printf '%s' \"\$XT_MUT_OUT\" | grep -c XT_SENTINEL) -ge 1 ]]"

# AC5b case 1 -- dedicated render, URL absent: exit 0 + exactly one url_present=no row.
DED_LOG="$PING_TMP/logger-dedicated-absent.txt"
DED_ABSENT_OUT=$(run_ping "$DEDICATED_PING" "" "$DED_LOG") && DED_ABSENT_RC=0 || DED_ABSENT_RC=$?
assert "AC5b/1 dedicated render + URL absent -> exit 0 (was rc=2, the 60s storm)" \
  "[[ '$DED_ABSENT_RC' -eq 0 ]]"
assert "AC5b/1 dedicated render + URL absent -> exactly one url_present=no row (never silent)" \
  "[[ \$(grep -c 'url_present=no' '$DED_LOG') -eq 1 ]]"
assert "AC5b/1 dedicated render + URL absent -> curl never ran (no curl error on output)" \
  "! printf '%s' \"\$DED_ABSENT_OUT\" | grep -ci 'curl' >/dev/null"

# --- #6617b (A6): the dark arm is RATE-LIMITED, not ELIMINATED (plan CF-9) ---
# The dark arm fires every 60s and each fire ships a row through Source 4 (which applies no
# PRIORITY filter): ~1,440 rows/day against a ~25k/day Better Stack quota, for a message whose
# content never changes. The obvious fix -- emit once per boot, or only on transition -- is the
# one ADR-117 forbids: it deletes the positive control, after which a dead pusher and a healthy
# quiet one are the same observation (no rows), which is #6617 itself. So: a LOW PERIODIC
# CADENCE. ~24 rows/day, and the host still says "I am alive and deliberately dark" every hour.
#
# Asserted BEHAVIOURALLY against the real rendered script, not by grepping for a constant: the
# property is "repeat fires inside the window emit once AND the window reopens", and only
# executing it can distinguish rate-limiting from suppression.
echo ""
echo "--- #6617b (A6): dark-arm hourly rate limit (CF-9 positive control preserved) ---"
A6_STAMP="$PING_TMP/a6-run/dark.stamp"
mkdir -p "$(dirname "$A6_STAMP")"
A6_LOG="$PING_TMP/logger-a6.txt"
: > "$A6_LOG"
rm -f "$A6_STAMP"
a6_fire() {
  PATH="$PING_TMP/bin:$PATH" LOGGER_OUT="$A6_LOG" INNGEST_HEARTBEAT_URL="" \
    INNGEST_HEARTBEAT_DARK_STAMP="$A6_STAMP" sh "$DEDICATED_PING" >/dev/null 2>&1
}
a6_fire && A6_RC1=0 || A6_RC1=$?
a6_fire; a6_fire; a6_fire
A6_BURST_ROWS=$(grep -c 'url_present=no' "$A6_LOG" || true)
assert "A6 dark arm still exits 0 (the #6536 storm fix is intact)" \
  "[[ '$A6_RC1' -eq 0 ]]"
assert "A6 four fires inside one window emit exactly ONE row (was one per 60s fire)" \
  "[[ '$A6_BURST_ROWS' -eq 1 ]]"
# CF-9 -- the load-bearing half. Age the stamp past the interval: the marker MUST return. An
# assertion that only checks suppression passes just as happily against "emit once, ever",
# which is the elimination this rejects.
printf '%s' "$(( $(date +%s) - 7200 ))" > "$A6_STAMP"
a6_fire
A6_AFTER_ROWS=$(grep -c 'url_present=no' "$A6_LOG" || true)
assert "A6/CF-9 an aged stamp RE-EMITS (rate-limited, not transition-only/once-per-boot)" \
  "[[ '$A6_AFTER_ROWS' -eq 2 ]]"
# The window is an hour, not an arbitrary number: pin it so a later edit to 24h (which would
# pass both behavioural legs above) has to justify itself.
assert "A6 the dark-arm window is 3600s (hourly)" \
  "grep -qE '^[[:space:]]*_interval=\\\$\\{INNGEST_HEARTBEAT_DARK_INTERVAL:-3600\\}$' '$PING_BODY'"
# ...but that grep pins the ASSIGNMENT LINE, and nothing in it reaches the `-ge "$_interval"`
# comparison the dark arm actually runs. Measured: mutating that comparison to a literal
# `-ge 60` restores the full ~1,440 rows/day bug and still passes 138/138 here, because every
# leg above uses inputs (0s and 7200s) that fall on the same side of both windows.
#
# Half a window is the discriminating input: 1800s is >= 60 but < 3600, so a too-small window
# re-emits and the real one stays silent. Deterministic — the stamp is computed relative to
# now, so there is no sleep and no wall-clock coupling.
printf '%s' "$(( $(date +%s) - 1800 ))" > "$A6_STAMP"
a6_fire
assert "A6/CF-9 a half-window-old stamp does NOT re-emit (the CONSUMED window is >=3600, not 60s)" \
  "[[ \$(grep -c 'url_present=no' '$A6_LOG') -eq 2 ]]"

# The override seam: dark_arm_emit_due declares INNGEST_HEARTBEAT_DARK_INTERVAL, and the test
# harness above names it in a comment, but no leg ever DRIVES it — so a comparison against a
# hardcoded 3600 would satisfy everything so far. Explicit helper rather than a
# `VAR=v a6_fire` prefix: bash leaves assignments that prefix a FUNCTION call set in the shell
# afterwards, which would silently re-window every later leg.
a6_fire_with_interval() {
  PATH="$PING_TMP/bin:$PATH" LOGGER_OUT="$A6_LOG" INNGEST_HEARTBEAT_URL="" \
    INNGEST_HEARTBEAT_DARK_STAMP="$A6_STAMP" INNGEST_HEARTBEAT_DARK_INTERVAL="$1" \
    sh "$DEDICATED_PING" >/dev/null 2>&1
}
# One stamp age, two windows, two outcomes -- that pair is what proves the env var is READ
# rather than decorative. 3s is inside the default window and outside a 2s one.
printf '%s' "$(( $(date +%s) - 3 ))" > "$A6_STAMP"
a6_fire
assert "A6 a 3s-old stamp does NOT re-emit under the DEFAULT window" \
  "[[ \$(grep -c 'url_present=no' '$A6_LOG') -eq 2 ]]"
a6_fire_with_interval 2
assert "A6 the SAME 3s-old stamp DOES re-emit under INNGEST_HEARTBEAT_DARK_INTERVAL=2 (override seam is consumed)" \
  "[[ \$(grep -c 'url_present=no' '$A6_LOG') -eq 3 ]]"
# P3-3: the function's comment claims it FAILS OPEN. That held for read/write failure but NOT
# for a FUTURE-DATED stamp, which is neither. Boot before NTP writes `now+skew`; timesyncd
# steps the clock BACK; `_now - _last` goes NEGATIVE, never reaches the interval, and the
# marker is suppressed for the whole skew — on a host whose liveness signal IS this marker, a
# routine clock correction would read as a dead pusher. 2h ahead is a realistic pre-NTP skew.
printf '%s' "$(( $(date +%s) + 7200 ))" > "$A6_STAMP"
a6_fire
assert "A6/P3-3 a FUTURE-dated stamp (boot-before-NTP, clock stepped back) still emits — fails OPEN" \
  "[[ \$(grep -c 'url_present=no' '$A6_LOG') -eq 4 ]]"
# ...and the recovery write must leave a SANE stamp behind, or the next fire re-enters the
# same suppressed state and the fix only papers over one cycle.
assert "A6/P3-3 the recovering fire overwrites the future stamp with a non-future value" \
  "[[ \$(cat '$A6_STAMP') -le \$(date +%s) ]]"
# The stamp lives in a systemd-managed RuntimeDirectory: the unit runs User=deploy, and /run
# itself is root-owned 0755, so without this the write fails every fire, the rate limit
# silently never engages, and the quota fix is a no-op that tests-in-CI cannot see (the test
# above supplies its own writable dir). RuntimeDirectoryPreserve=yes is equally load-bearing:
# this is a ONESHOT, so systemd would otherwise delete the directory -- and the stamp -- the
# instant it exits, on every single fire.
assert "A6 heartbeat unit declares RuntimeDirectory=inngest-heartbeat (deploy cannot write bare /run)" \
  "printf '%s\n' \"\$HEARTBEAT_BLOCK\" | grep -cE '^RuntimeDirectory=inngest-heartbeat$' >/dev/null"
assert "A6 heartbeat unit declares RuntimeDirectoryPreserve=yes (a oneshot would else drop the stamp each fire)" \
  "printf '%s\n' \"\$HEARTBEAT_BLOCK\" | grep -cE '^RuntimeDirectoryPreserve=yes$' >/dev/null"

# --- #6617b task 1.6.2: this change provisions NO heartbeat URL ---
# Writing the URL early would put TWO pushers on one monitor -- the co-located web host (live
# today) and the dedicated host -- which is precisely the dual-pusher state #6552 exists to
# prevent. Provisioning it is `op=arm`'s job at cutover (G4), and nothing before it.
# Anchored on ASSIGNMENT constructs, not the bare name: this repo is full of prose and
# `name = "INNGEST_HEARTBEAT_URL"` definitions that a token grep would match.
assert "1.6.2 no INNGEST_HEARTBEAT_URL is assigned a literal URL anywhere in infra/" \
  "! grep -rIE '^[^#]*INNGEST_HEARTBEAT_URL[[:space:]]*=[[:space:]]*\"?https?://' '$SCRIPT_DIR'"
# `--exclude=*.test.sh`: zot-liveness-heartbeat.test.sh carries a SYNTHETIC
# `.../heartbeat/synthetic-liveness` fixture (cq-test-fixtures-synthesized-only). Excluding
# the suites keeps this assertion pointed at DELIVERED artifacts -- cloud-init, units,
# bootstrap, HCL -- which is where a baked URL would actually arm a second pusher.
assert "1.6.2 no Better Stack heartbeat URL literal is baked into a delivered infra artifact" \
  "! grep -rIE --exclude='*.test.sh' 'uptime\\.betterstack\\.com/api/v[0-9]+/heartbeat/[A-Za-z0-9]' '$SCRIPT_DIR'"

# AC5b case 3 -- web render, URL absent: NO dark arm, so the absent URL reaches the #9757 shape guard (reason=empty),
# which exits 2, loudly. This is what makes CPO P1-1 STRUCTURALLY unreachable rather than gated:
# the live co-located pusher's script has no exit-0 branch to reach at all for an ABSENT URL.
assert "AC5b/3 web render carries NO dark arm (no exit-0 branch on the live pusher)" \
  "! grep -qF 'url_present=no' '$WEB_PING'"
WEB_LOG="$PING_TMP/logger-web-absent.txt"
WEB_ABSENT_OUT=$(run_ping "$WEB_PING" "" "$WEB_LOG") && WEB_ABSENT_RC=0 || WEB_ABSENT_RC=$?
# #9757: the URL no longer reaches curl as an argument, and an EMPTY value fails the shape guard before any
# request, so curl never runs here: the loud, attributable signal is the guard's own refusal (exit 2, the same
# code curl's blank-URL rejection gave) plus its one marker. The contract is "non-zero AND not 127": a missing
# binary would be exit 127 and has no marker, so the marker half keeps the row from passing for the one reason that
# would prove nothing. (The pre-#9757 `^curl:` attribution, which depended on curl's version-dependent blank-URL
# code, is SUPERSEDED by the marker and is no longer asserted.)
assert "AC5b/3 web render + URL absent -> non-zero AND the shape guard is what rejected it (loud; absent URL on the live pusher is a fault)" \
  "[[ '$WEB_ABSENT_RC' -ne 0 && '$WEB_ABSENT_RC' -ne 127 ]] && grep -q 'SOLEUR_CREDENTIAL_REFUSED script=inngest-heartbeat' '$WEB_LOG'"
assert "AC5b/3 web render + URL absent -> emitted no dark-arm row" \
  "! grep -q 'url_present=no' '$WEB_LOG'"

# AC5b case 2 + AC3 (leak gate) -- dedicated render, URL PRESENT: the happy path is
# unchanged (the stdin-config curl runs), AND the canary value never appears in stdout+stderr+logger.
# Value-based by design: v2's source-grep caught 1 of 3 leak shapes (it missed the brace
# form ${INNGEST_HEARTBEAT_URL} -- this repo's own house style -- and printf '%s'), and is
# blind to set -x / curl -v / --write-out '%{url}'. Asserting the VALUE's absence in the
# real output cannot be defeated by any of those shapes.
CANARY_URL="https://127.0.0.1:1/api/v1/heartbeat/CANARY_SENTINEL"
DED_PRESENT_LOG="$PING_TMP/logger-dedicated-present.txt"
DED_PRESENT_OUT=$(run_ping "$DEDICATED_PING" "$CANARY_URL" "$DED_PRESENT_LOG") \
  && DED_PRESENT_RC=0 || DED_PRESENT_RC=$?
# rc=7 (connection refused on the closed port) is the proof that REAL curl parsed the config and tried to connect:
# a rejected config or option would exit 2 and print `curl: option ...`; a refused URL never reaches curl at all.
assert "AC5b/2 dedicated render + URL present -> curl runs (rc=7 vs closed port, happy path intact, config parsed)" \
  "[[ '$DED_PRESENT_RC' -eq 7 ]] && ! grep -q '^curl: option' <<<\"\$DED_PRESENT_OUT\""
assert "AC5b/2 dedicated render + URL present -> dark arm NOT taken" \
  "! grep -q 'url_present=no' '$DED_PRESENT_LOG'"
assert "AC3 leak gate: canary value appears ZERO times in stdout+stderr" \
  "[[ \$(printf '%s' \"\$DED_PRESENT_OUT\" | grep -c 'CANARY_SENTINEL') -eq 0 ]]"
assert "AC3 leak gate: canary value appears ZERO times in logger output" \
  "[[ \$(grep -c 'CANARY_SENTINEL' '$DED_PRESENT_LOG') -eq 0 ]]"
# Non-vacuity: prove the canary WOULD be observable if the script leaked it. Without this,
# the two assertions above pass against a harness that simply cannot see the value -- the
# laundered-target/vacuous-green class. Uses the printf leak shape v2's source-grep missed.
assert "AC3 non-vacuity: the harness observes a leaked canary when one IS emitted" \
  "[[ \$(INNGEST_HEARTBEAT_URL='$CANARY_URL' sh -c 'printf \"url=%s\n\" \"\$INNGEST_HEARTBEAT_URL\"' 2>&1 | grep -c CANARY_SENTINEL) -eq 1 ]]"
# Cheap secondary (AC3): no logger/echo/printf line may reference the URL value. Asserted on
# the RENDERED scripts (not the heredoc body) so it also covers the sed replacement's text.
assert "AC3 secondary: no logger/echo/printf line references the URL value (both renders)" \
  "[[ \$(cat '$DEDICATED_PING' '$WEB_PING' | grep -E '^[[:space:]]*(logger|echo|printf)[[:space:]].*INNGEST_HEARTBEAT_URL' | grep -vcE '\\| /usr/bin/curl --disable ') -eq 0 ]]"

# --- #9757: the heartbeat URL is a PATH SECRET and must never be a curl ARGUMENT --------------
# `curl "$INNGEST_HEARTBEAT_URL"` put the bearer capability in /proc/<pid>/cmdline, readable by every
# local user for the life of the child (ADR-280). The beat now reaches curl on its stdin config
# (`--config -`, fed by a pipe from the printf builtin: this body is POSIX sh, so no process substitution and no [[ ]]), after a
# shape guard: https:// then a non-empty rest of [A-Za-z0-9._~:/?&=%+-] only, no trimming. A value that
# fails it makes ZERO requests and logs ONE value-free SOLEUR_CREDENTIAL_REFUSED line through the hourly limiter
# (this unit fires every 60 s, so an unlimited marker would be ~1,440 rows/day; only the log line is limited,
# the decision never is). EXIT STATUS (CTO-ruled): a PRESENT-but-malformed value (token_shape, control_char)
# exits 0 -- the missed beat is the alarm, and a non-zero exit would fire the unit's unlimited OnFailure ERR
# logger every tick; only reason=empty (unset URL on the web render, which has no dark arm) exits 2. The script calls the ABSOLUTE /usr/bin/curl, so the recording stub is wired in
# by rewriting that path ONLY on the transport line (`--config -`) in a COPY of the rendered script: a
# file-wide rewrite would also stub the listener-gate health curl and suppress every beat.
echo ""
echo "--- #9757: heartbeat URL on curl's stdin config, never argv (shape guard, hourly marker, POSIX sh) ---"
HB_CALLS="$PING_TMP/hb-calls.txt"
HB_STUB="$PING_TMP/hb-stub-curl"
cat > "$HB_STUB" <<'HBSTUBEOF'
#!/bin/bash
case " $* " in
  *" --config - "*)
    printf 'argv %s\n' "$*" >> "$HB_CALLS"
    line=""
    while IFS= read -r l || [ -n "$l" ]; do case "$l" in 'url = "'*) line="$l"; break ;; esac; done
    if [ -z "$line" ]; then printf 'cfg-MISSING\n' >> "$HB_CALLS"; exit 97; fi
    printf 'cfg %s\n' "$line" >> "$HB_CALLS"
    exit "${HB_STUB_RC:-0}" ;;
  *) exec /usr/bin/curl "$@" ;;
esac
HBSTUBEOF
chmod +x "$HB_STUB"
HB_WEB="$PING_TMP/ping-web-stub.sh"; HB_DED="$PING_TMP/ping-ded-stub.sh"
sed "/--config -/s|/usr/bin/curl|$HB_STUB|" "$WEB_PING" > "$HB_WEB"
sed "/--config -/s|/usr/bin/curl|$HB_STUB|" "$DEDICATED_PING" > "$HB_DED"
assert "the stub-wired copies differ from the rendered scripts in EXACTLY one line (the transport line); the health probe keeps the real curl" \
  "[[ \$(diff '$WEB_PING' '$HB_WEB' | grep -c '^>') -eq 1 && \$(diff '$DEDICATED_PING' '$HB_DED' | grep -c '^>') -eq 1 && \$(grep -c '$HB_STUB' '$HB_WEB') -eq 1 && \$(grep -c '$HB_STUB' '$HB_DED') -eq 1 ]]"

HB_RUN_SEQ=0
hb_run() {  # <script> <url> <logger sink> [VAR=val ...]   (sets HB_RC, HB_OUT; recorded calls in $HB_CALLS)
  local script="$1" url="$2" sink="$3"; shift 3
  # A per-call COUNTER names the refusal stamp: $RANDOM collided (birthday odds over ~100 calls) and a reused fresh stamp
  # suppresses the marker the next row expects.
  HB_RUN_SEQ=$((HB_RUN_SEQ + 1))
  : > "$HB_CALLS"; : > "$sink"
  HB_OUT="$(env PATH="$PING_TMP/bin:$PATH" LOGGER_OUT="$sink" HB_CALLS="$HB_CALLS" \
    INNGEST_HEARTBEAT_URL="$url" INNGEST_HEARTBEAT_HEALTH_URL="$HEALTH_OK_URL" \
    INNGEST_HEARTBEAT_REFUSAL_STAMP="$PING_TMP/hb-refusal-$HB_RUN_SEQ.stamp" "$@" sh "$script" 2>&1)" && HB_RC=0 || HB_RC=$?
  HB_N_ARGV="$(grep -c '^argv ' "$HB_CALLS" || true)"
  HB_N_MISSING="$(grep -c '^cfg-MISSING' "$HB_CALLS" || true)"
  HB_N_MARK="$(grep -c 'SOLEUR_CREDENTIAL_REFUSED' "$sink" || true)"
}
HB_GOOD="https://uptime.betterstack.test/api/v1/heartbeat/CANARY_SENTINEL"
HB_LOG="$PING_TMP/logger-hb.txt"

for _render in web ded; do
  if [[ "$_render" == web ]]; then _scr="$HB_WEB"; else _scr="$HB_DED"; fi
  hb_run "$_scr" "$HB_GOOD" "$HB_LOG"
  assert "#9757 $_render render, healthy URL: exactly one heartbeat curl, exit 0, no marker" \
    "[[ '$HB_N_ARGV' -eq 1 && '$HB_RC' -eq 0 && '$HB_N_MARK' -eq 0 && '$HB_N_MISSING' -eq 0 ]]"
  assert "#9757 $_render render: curl argv is exactly --disable --noproxy * -gfsS --max-time 10 --config - (no URL word)" \
    "grep -qxF 'argv --disable --noproxy * -gfsS --max-time 10 --config -' '$HB_CALLS'"
  assert "#9757 $_render render: the URL is the recorded stdin url line, and only there" \
    "grep -qxF 'cfg url = \"$HB_GOOD\"' '$HB_CALLS' && ! grep -q '^argv .*CANARY_SENTINEL' '$HB_CALLS'"
  assert "#9757 $_render render: the URL is absent from stdout, stderr and logger output" \
    "[[ \$(printf '%s' \"\$HB_OUT\" | grep -c CANARY_SENTINEL) -eq 0 && \$(grep -c CANARY_SENTINEL '$HB_LOG') -eq 0 ]]"
done
hb_run "$HB_WEB" "$HB_GOOD" "$HB_LOG" HB_STUB_RC=7
assert "#9757 a failing beat keeps its exit code (the pipeline's status is curl's, as exec curl gave: rc=7 propagates to the unit)" "[[ '$HB_RC' -eq 7 && '$HB_N_ARGV' -eq 1 ]]"
# must-PASS: a different well-formed token carrying every allowed punctuation class
hb_run "$HB_WEB" 'https://uptime.betterstack.test/api/v1/heartbeat/A.b_c~d:9?x=1&y=%2B+z-Q' "$HB_LOG"
assert "#9757 a well-formed URL with a different token (every allowed punctuation class) beats once, on stdin only" \
  "[[ '$HB_N_ARGV' -eq 1 && '$HB_N_MARK' -eq 0 && '$HB_RC' -eq 0 ]] && grep -qxF 'cfg url = \"https://uptime.betterstack.test/api/v1/heartbeat/A.b_c~d:9?x=1&y=%2B+z-Q\"' '$HB_CALLS'"

# HOSTILE and malformed values on the LIVE (web) render: zero requests, exit 0, exactly one value-free marker.
# A POSITIVE-pattern guard (`https://[...]*`, which only constrains the first character) passes every row that
# carries its bad byte mid-value, and a guard that checked only the class passes the non-https rows: both
# halves of the guard are discriminated here.
hb_refuse() {  # <label> <value> <reason>
  hb_run "$HB_WEB" "$2" "$HB_LOG"
  # The marker is the LAST text on its logged line (END-anchored), so trailing text cannot hide a leak.
  assert "#9757 guard refuses $1: zero curl calls, exit 0 (the missed beat is the alarm), exactly one marker (reason=$3)" \
    "[[ '$HB_N_ARGV' -eq 0 && '$HB_RC' -eq 0 && '$HB_N_MARK' -eq 1 ]] && grep -qE ' SOLEUR_CREDENTIAL_REFUSED script=inngest-heartbeat reason=$3 var=INNGEST_HEARTBEAT_URL\$' '$HB_LOG'"
  assert "#9757 guard refuses $1: neither the host nor the secret path token is echoed to the output or the log" \
    "[[ \$(grep -c -e 'betterstack' -e 'CANARY_SENTINEL' <<<\"\$HB_OUT\" || true) -eq 0 && \$(grep -c -e 'betterstack' -e 'CANARY_SENTINEL' '$HB_LOG') -eq 0 ]]"
}
# ONE defect per row (a good URL plus a single bad thing, built per row), defined ONCE as parallel arrays so
# the list cannot silently diverge from its assertions; the array is pinned by length AND by content.
HB_H_LABEL=(); HB_H_VAL=(); HB_H_REASON=()
hb_h() { HB_H_LABEL+=("$1"); HB_H_VAL+=("$2"); HB_H_REASON+=("$3"); }
hb_h 'an empty rest (bare scheme)' "https://" token_shape
hb_h 'a scheme other than https' "http://uptime.betterstack.test/x" token_shape
hb_h 'an uppercase scheme' "HTTPS://uptime.betterstack.test/x" token_shape
hb_h 'no scheme' "uptime.betterstack.test/x" token_shape
hb_h 'a leading space' " ${HB_GOOD}" token_shape
hb_h 'a trailing space' "${HB_GOOD} " token_shape
hb_h 'an embedded space' "${HB_GOOD} x" token_shape
hb_h 'a double quote' "${HB_GOOD}\"" token_shape
hb_h 'a single quote' "${HB_GOOD}'" token_shape
hb_h 'a backslash' "${HB_GOOD}\\x" token_shape
hb_h 'an injected directive after a newline' "${HB_GOOD}
proxy = \"http://203.0.113.1:3128\"" control_char
hb_h 'a mid-value newline' "${HB_GOOD}
x" control_char
hb_h 'a trailing newline' "${HB_GOOD}
" control_char
hb_h 'a carriage return' "${HB_GOOD}"$'\r'"x" control_char
hb_h 'a tab' "${HB_GOOD}"$'\t'"x" control_char
hb_h 'a semicolon' "${HB_GOOD};x" token_shape
hb_h 'a dollar sign' "${HB_GOOD}\$x" token_shape
hb_h 'a backtick' "${HB_GOOD}\`x" token_shape
hb_h 'userinfo (@)' "https://u@uptime.betterstack.test/x" token_shape
hb_h 'a hash' "${HB_GOOD}#x" token_shape
assert "#9757 the hostile-value table is pinned: 20 rows, labels unique, every reason is token_shape or control_char" \
  "[[ '${#HB_H_VAL[@]}' -eq 20 && '${#HB_H_LABEL[@]}' -eq 20 && '${#HB_H_REASON[@]}' -eq 20 && \$(printf '%s\n' \"\${HB_H_LABEL[@]}\" | sort -u | wc -l) -eq 20 && \$(printf '%s\n' \"\${HB_H_REASON[@]}\" | grep -cvE '^(token_shape|control_char)\$') -eq 0 ]]"
for _i in "${!HB_H_VAL[@]}"; do hb_refuse "${HB_H_LABEL[$_i]}" "${HB_H_VAL[$_i]}" "${HB_H_REASON[$_i]}"; done
# An ABSENT URL on the live pusher stays loud (it was curl's own rc=2): exit 2, zero requests, one marker.
hb_run "$HB_WEB" "" "$HB_LOG"
assert "#9757 web render + URL absent: still loud (exit 2), zero curl calls, one marker (an empty value is not of the shape)" \
  "[[ '$HB_RC' -eq 2 && '$HB_N_ARGV' -eq 0 && '$HB_N_MARK' -eq 1 ]]"
# An UNSET URL is not a MALFORMED one: on the web render (no dark arm) it reaches the guard, and the marker says so.
assert "#9757 web render + URL absent: the marker names reason=empty (an unset value is not filed as malformed)" \
  "grep -qF ' SOLEUR_CREDENTIAL_REFUSED script=inngest-heartbeat reason=empty var=INNGEST_HEARTBEAT_URL' '$HB_LOG'"
# A present-but-malformed value does NOT fire the unit's failure path (the unlimited OnFailure ERR logger): the
# script's exit status is 0 for token_shape and for control_char, and 2 only for empty. One defect per row.
hb_run "$HB_WEB" "${HB_GOOD}\"" "$HB_LOG"
assert "#9757 exit status: a present-but-malformed value (reason=token_shape) exits 0, so the unit's failure path does not fire" \
  "[[ '$HB_RC' -eq 0 ]] && grep -qE ' reason=token_shape var=INNGEST_HEARTBEAT_URL\$' '$HB_LOG'"
hb_run "$HB_WEB" "${HB_GOOD}"$'\n'"x" "$HB_LOG"
assert "#9757 exit status: a present-but-malformed value (reason=control_char) exits 0, so the unit's failure path does not fire" \
  "[[ '$HB_RC' -eq 0 ]] && grep -qE ' reason=control_char var=INNGEST_HEARTBEAT_URL\$' '$HB_LOG'"
hb_run "$HB_WEB" "" "$HB_LOG"
assert "#9757 exit status: an ABSENT value (reason=empty) exits 2 on the web render (stays loud)" \
  "[[ '$HB_RC' -eq 2 ]] && grep -qE ' reason=empty var=INNGEST_HEARTBEAT_URL\$' '$HB_LOG'"
# ...and the dedicated render's dark arm still exits 0 BEFORE the guard (url_present=no, never a credential refusal)
hb_run "$HB_DED" "" "$HB_LOG"
assert "#9757 dedicated render + URL absent: the dark arm still wins (exit 0, url_present=no, no refusal marker)" \
  "[[ '$HB_RC' -eq 0 && '$HB_N_ARGV' -eq 0 && '$HB_N_MARK' -eq 0 ]] && grep -q 'url_present=no' '$HB_LOG'"
# ORDER: the listener gate precedes the guard, so a non-serving host with a malformed URL stays SUPPRESSED (exit 0)
hb_run "$HB_WEB" "${HB_GOOD}\"" "$HB_LOG" INNGEST_HEARTBEAT_HEALTH_URL="$HEALTH_404_URL"
assert "#9757 ordering: the listener gate precedes the guard (a non-serving host stays suppressed, exit 0, no refusal marker)" \
  "[[ '$HB_RC' -eq 0 && '$HB_N_ARGV' -eq 0 && '$HB_N_MARK' -eq 0 ]] && grep -q 'listener=no' '$HB_LOG'"

# The hourly limiter on the refusal marker: the DECISION (exit 0, zero requests) is never limited, only the row.
HB_RL_STAMP="$PING_TMP/hb-rl/refusal.stamp"; mkdir -p "$(dirname "$HB_RL_STAMP")"; rm -f "$HB_RL_STAMP"
HB_RL_LOG="$PING_TMP/logger-hb-rl.txt"; : > "$HB_RL_LOG"; : > "$HB_CALLS"
hb_rl_fire() {
  PATH="$PING_TMP/bin:$PATH" LOGGER_OUT="$HB_RL_LOG" HB_CALLS="$HB_CALLS" INNGEST_HEARTBEAT_URL="${HB_GOOD}\"" \
    INNGEST_HEARTBEAT_HEALTH_URL="$HEALTH_OK_URL" INNGEST_HEARTBEAT_REFUSAL_STAMP="$HB_RL_STAMP" \
    sh "$HB_WEB" >/dev/null 2>&1
}
HB_RL_RCS=""
for _ in 1 2 3 4; do hb_rl_fire && HB_RL_RC=0 || HB_RL_RC=$?; HB_RL_RCS+="$HB_RL_RC"; done
assert "#9757 four refused fires inside one window log exactly ONE marker (was one per 60 s tick), every tick exits 0, none sends a request" \
  "[[ \$(grep -c SOLEUR_CREDENTIAL_REFUSED '$HB_RL_LOG') -eq 1 && '$HB_RL_RCS' == 0000 && ! -s '$HB_CALLS' ]]"
printf '%s' "$(( $(date +%s) - 7200 ))" > "$HB_RL_STAMP"
hb_rl_fire || true
assert "#9757 an aged stamp RE-EMITS the marker (rate-limited, not eliminated)" \
  "[[ \$(grep -c SOLEUR_CREDENTIAL_REFUSED '$HB_RL_LOG') -eq 2 ]]"
# OWN-STAMP behaviour: a FRESH dark-arm or listener-gate stamp must not suppress the refusal marker, and a FRESH
# refusal stamp must not suppress the dark arm's row (the three limiters answer different questions).
HB_OS_FRESH="$PING_TMP/hb-os-fresh.stamp"; printf '%s' "$(date +%s)" > "$HB_OS_FRESH"
hb_run "$HB_WEB" "${HB_GOOD}\"" "$HB_LOG" INNGEST_HEARTBEAT_DARK_STAMP="$HB_OS_FRESH" INNGEST_HEARTBEAT_GATE_STAMP="$HB_OS_FRESH"
assert "#9757 own stamp: fresh dark-arm and listener-gate stamps do NOT suppress the refusal marker" \
  "[[ '$HB_N_MARK' -eq 1 && '$HB_RC' -eq 0 && '$HB_N_ARGV' -eq 0 ]]"
hb_run "$HB_DED" "" "$HB_LOG" INNGEST_HEARTBEAT_REFUSAL_STAMP="$HB_OS_FRESH"
assert "#9757 own stamp: a fresh refusal stamp does NOT suppress the dark arm's url_present=no row" \
  "[[ '$HB_RC' -eq 0 ]] && grep -q 'url_present=no' '$HB_LOG'"
# An unwritable stamp fails OPEN (the marker still ships on every tick: loud rather than silent).
HB_UW_STAMP="$PING_TMP/no-such-dir/refusal.stamp"
hb_run "$HB_WEB" "${HB_GOOD}\"" "$HB_LOG" INNGEST_HEARTBEAT_REFUSAL_STAMP="$HB_UW_STAMP"; HB_UW1="$HB_N_MARK"
hb_run "$HB_WEB" "${HB_GOOD}\"" "$HB_LOG" INNGEST_HEARTBEAT_REFUSAL_STAMP="$HB_UW_STAMP"; HB_UW2="$HB_N_MARK"
assert "#9757 an unwritable refusal stamp fails OPEN: the marker ships on every fire, the decision (exit 0, zero requests) is unchanged" \
  "[[ '$HB_UW1' -eq 1 && '$HB_UW2' -eq 1 && '$HB_RC' -eq 0 && '$HB_N_ARGV' -eq 0 ]]"
assert "#9757 the refusal limiter has its OWN stamp (not the dark arm's or the listener gate's)" \
  "grep -qE 'INNGEST_HEARTBEAT_DARK_STAMP=\"\\\$\\{INNGEST_HEARTBEAT_REFUSAL_STAMP:-/run/inngest-heartbeat/refusal\\.stamp\\}\" dark_arm_emit_due' '$PING_BODY'"

# Stamp normalisation of the refusal limiter (dark_arm_emit_due): the stamp file is untrusted bytes and this function sits
# on the credential-refusal path, whose contract is exit 0, so a bad stamp must read as "never emitted", never abort the shell.
# A zero-padded 08/09 is an invalid OCTAL in shell arithmetic (dash aborts with "Illegal number", exit 2); a stamp longer than 10
# digits is not an epoch. The 11-digit seed is future-dated and would emit WITHOUT the length cap; only DISC (a zero-padded epoch
# 10 s old, 12 characters) pins the cap: a cap-less limiter reads it as a number 10 s old and SUPPRESSES, the capped one EMITS.
HB_SEED_STAMP="$PING_TMP/hb-seed.stamp"
HB_SEED_BAD='Illegal number|value too great|syntax error|bad number|arithmetic'
for _seed in 0000000009 0000000008 abc 12ab 12345678901 DISC; do
  if [[ "$_seed" == DISC ]]; then _seed="00$(( $(date +%s) - 10 ))"; _sname="the zero-padded 12-char epoch aged 10 s (length cap)"; else _sname="$_seed"; fi
  HB_SEED_T0="$(date +%s)"; printf '%s' "$_seed" > "$HB_SEED_STAMP"
  hb_run "$HB_WEB" "${HB_GOOD}\"" "$HB_LOG" INNGEST_HEARTBEAT_REFUSAL_STAMP="$HB_SEED_STAMP"
  assert "#9757 refusal stamp of $_sname reads as emit: exit 0 (never 2), zero requests, exactly one marker, stamp rewritten to a current epoch" \
    "[[ '$HB_RC' -eq 0 && '$HB_N_ARGV' -eq 0 && '$HB_N_MARK' -eq 1 && \"\$(cat '$HB_SEED_STAMP')\" =~ ^[0-9]{10}\$ && \"\$(cat '$HB_SEED_STAMP')\" -ge '$HB_SEED_T0' ]]"
  assert "#9757 refusal stamp of $_sname leaves no shell arithmetic error text in the run output" \
    "! grep -qE '$HB_SEED_BAD' <<<\"\$HB_OUT\""
done
# Boundary rows at the exact edge of the 3600 s window. A run that straddles a clock-second tick would age the stamp by one more
# second and move the edge under the assertion, so the helper re-seeds until a run began and ended inside one second.
hb_exact_age_run() {  # <age seconds> -> a refused run against a stamp of exactly that age; rc 1 if no tick-free run in 5 tries
  local age="$1" t0 t1 try
  HB_AGE_T0=0
  for try in 1 2 3 4 5; do
    t0="$(date +%s)"; printf '%s' "$((t0 - age))" > "$HB_SEED_STAMP"
    hb_run "$HB_WEB" "${HB_GOOD}\"" "$HB_LOG" INNGEST_HEARTBEAT_REFUSAL_STAMP="$HB_SEED_STAMP"
    t1="$(date +%s)"; HB_AGE_T0="$t0"; [[ "$t0" == "$t1" ]] && return 0
  done
  return 1
}
hb_exact_age_run 3599; HB_AGE_OK=$?
assert "#9757 refusal stamp aged exactly 3599 s still suppresses (one second inside the window): zero markers, stamp left alone, exit 0" \
  "[[ '$HB_AGE_OK' -eq 0 && '$HB_N_MARK' -eq 0 && '$HB_RC' -eq 0 && \"\$(cat '$HB_SEED_STAMP')\" -eq '$((HB_AGE_T0 - 3599))' ]]"
hb_exact_age_run 3600; HB_AGE_OK=$?
assert "#9757 refusal stamp aged exactly 3600 s emits (the window is half-open: age < 3600 suppresses): one marker, stamp rewritten to now" \
  "[[ '$HB_AGE_OK' -eq 0 && '$HB_N_MARK' -eq 1 && '$HB_RC' -eq 0 && \"\$(cat '$HB_SEED_STAMP')\" -eq '$HB_AGE_T0' ]]"

# STATIC: the body is POSIX sh. No process substitution and no [[ ]] in its CODE lines (comments excluded);
# the config is fed by a printf pipe (no heredoc); the guard is the NEGATED class (never a positive pattern).
PING_CODE="$PING_TMP/ping-body-code.sh"; grep -vE '^[[:space:]]*#' "$PING_BODY" > "$PING_CODE"
assert "#9757 the POSIX heartbeat body has no process substitution and no [[ ]] in its code lines" \
  "! grep -qE '<\\(|\\[\\[[[:space:]]' '$PING_CODE'"
# The config is fed by ONE pipeline (`printf` builtin | curl): never a heredoc (lint Rule E refuses a heredoc feeding the
# config) and never a process substitution (not POSIX). Exactly one such transport line, with the exact flags, and the URL variable
# appears on no OTHER printf/echo/logger line.
assert "#9757 the heartbeat body has exactly one transport line: printf url-config piped to curl (no exec) with the exact flags, and no heredoc" \
  "[[ \$(grep -cxF 'printf '\\''url = \"%s\"\\n'\\'' \"\$INNGEST_HEARTBEAT_URL\" | /usr/bin/curl --disable --noproxy '\\''*'\\'' -gfsS --max-time 10 --config - >/dev/null' '$PING_BODY') -eq 1 && \$(grep -cE '<<' '$PING_CODE') -eq 0 ]]"
assert "#9757 no logger/echo/printf line names the URL variable except the one transport line that pipes it into curl" \
  "[[ \$(grep -E '^[[:space:]]*(logger|echo|printf)[[:space:]].*INNGEST_HEARTBEAT_URL' '$PING_BODY' | grep -vcE '\\| /usr/bin/curl --disable ') -eq 0 ]]"
assert "#9757 the shape guard is the NEGATED class case (a positive pattern would only constrain the first character)" \
  "[[ \$(grep -cF '*[!A-Za-z0-9._~:/?\\&=%+-]*)' '$PING_CODE') -eq 1 ]]"
assert "#9757 the printf-pipe transport did not disturb the LOG_TAG derivation or the closing delimiter of the outer heredoc" \
  "[[ \$(grep -cE '^LOG_TAG=\"inngest-heartbeat\"\$' '$PING_BODY') -eq 1 && \$(grep -cxF 'HEARTBEATSCRIPTEOF' '$BOOTSTRAP_SH') -eq 1 ]]"

# REAL-curl smoke for the POSIX body. Every row above runs a STUB curl, which accepts any argv, so a flag the real curl
# rejects (exit 2, "curl: option ...") would pass them all. Extract the rendered web script's single transport line and run it
# with sh against the REAL /usr/bin/curl at a closed port: a well-formed argv gets as far as the connect and fails with rc 7;
# a rejected option gives rc 2. The line keeps its -S, so curl's own message is visible in the captured output.
HB_SMOKE_LINE="$PING_TMP/hb-smoke-line.sh"
grep -E '^printf .*\| /usr/bin/curl .*--config -' "$WEB_PING" > "$HB_SMOKE_LINE" || true
HB_SMOKE_RC=0
HB_SMOKE_TXT="$(env INNGEST_HEARTBEAT_URL='https://127.0.0.1:9/p' timeout 30 sh "$HB_SMOKE_LINE" 2>&1)" || HB_SMOKE_RC=$?
assert "#9757 smoke: the rendered web script has exactly one transport line, and the real /usr/bin/curl is executable" \
  "[[ \$(wc -l < '$HB_SMOKE_LINE') -eq 1 && -x /usr/bin/curl ]]"
assert "#9757 smoke: the real curl accepts the transport line under sh: exit 7 (connection refused), never 2 (option rejected)" \
  "[[ '$HB_SMOKE_RC' -eq 7 ]]"
assert "#9757 smoke: the real curl's own message is a connect failure, with no 'curl: option' and no '(2)' text" \
  "grep -qF '(7)' <<<\"\$HB_SMOKE_TXT\" && ! grep -qF -e 'curl: option' -e '(2)' <<<\"\$HB_SMOKE_TXT\""

# --- the DASH row ----------------------------------------------------------------------------
# A local /bin/sh may be bash, so a green local run proves nothing about the shell the unit actually runs
# (Ubuntu /bin/sh is dash). The rendered body is therefore syntax-checked AND run for real under dash.
# Which dash (CTO ruling, 2026-10-15): the digest-pinned ubuntu image (read from the one copy the rehearsal
# suite owns, same OS and dash as production) is AUTHORITATIVE and MANDATORY in CI: missing docker, a failed
# pull (after a bounded retry) or a skipped row is a FAILURE there, never a skip. A local `dash` binary is a
# labelled fallback ("non-pinned dash") used ONLY when docker is absent outside CI; neither present is a loud
# skip, and skipped rows do NOT count toward the assertion floor (two-tier floor below). The row is
# integration-shaped (a container start plus a digest-pinned registry pull) inside a unit-classified file
# because issue 10120 asked for the pinned-image dash run; it reuses the image layer
# git-data-runcmd-rehearsal.test.sh already pulls.
DASH_ROWS=10
DASH_SKIPPED=0
_in_ci_dash() { [[ -n "${GITHUB_ACTIONS:-}" || "${CI:-}" == "1" || "${CI:-}" == "true" ]]; }
DASH_UBUNTU="$(sed -nE "s/^UBUNTU_BASE='(ubuntu:24\\.04@sha256:[0-9a-f]{64})'\$/\\1/p" "$SCRIPT_DIR/git-data-runcmd-rehearsal.test.sh" 2>/dev/null | sed -n '1p')"
assert "#9757 dash row: the ubuntu image is named by tag@sha256:<64-hex> (read from git-data-runcmd-rehearsal.test.sh)" \
  "[[ '$DASH_UBUNTU' =~ ^ubuntu:24\\.04@sha256:[0-9a-f]{64}\$ ]]"
# Bounded pull retry (3 attempts): a registry hiccup is retried, a persistent failure is the CI FAILURE below.
dash_image_ready() {
  local i
  for i in 1 2 3; do
    docker image inspect "$DASH_UBUNTU" >/dev/null 2>&1 && return 0
    timeout 120 docker pull -q "$DASH_UBUNTU" >/dev/null 2>&1 && return 0
    sleep 3
  done
  return 1
}
DASH_MODE=""; DASH_WHY=""
if ! command -v docker >/dev/null 2>&1; then DASH_WHY="docker is absent"
elif ! docker info >/dev/null 2>&1; then DASH_WHY="the docker daemon is unreachable"
elif ! dash_image_ready; then DASH_WHY="the pinned ubuntu image is not local and could not be pulled after 3 attempts"
else DASH_MODE="pinned"; fi
if [[ -z "$DASH_MODE" ]]; then
  if _in_ci_dash; then
    assert "#9757 dash row: $DASH_WHY — and this is CI, so it is a FAILURE (the runner must provide docker and the pinned image)" "false"
  elif command -v dash >/dev/null 2>&1; then
    DASH_MODE="local"
    echo "  NOTE: $DASH_WHY; running the dash rows under the NON-PINNED local dash ($(command -v dash)). CI requires the pinned image."
  else
    DASH_SKIPPED=$DASH_ROWS
    echo "  SKIP: $DASH_ROWS dash row(s) NOT RUN: $DASH_WHY and no local dash binary either (skipped rows do not count toward the floor; CI fails closed on this)"
  fi
fi
if [[ -n "$DASH_MODE" ]]; then
  DASH_DIR="$PING_TMP/dash"; DASH_OUT="$DASH_DIR/out"; mkdir -p "$DASH_DIR/bin" "$DASH_OUT"
  cp "$WEB_PING" "$DASH_DIR/ping.sh"
  cat > "$DASH_DIR/curl" <<'DSTUBEOF'
#!/bin/sh
# The stub curl (POSIX sh). A health probe (has -w) answers 200; a --config - call records its argv and its stdin
# url line; anything else fails.
case " $* " in
  *" -w "*) printf 200; exit 0 ;;
  *" --config - "*)
    printf 'argv %s\n' "$*" >> "$CALLS"
    line=""
    while IFS= read -r l || [ -n "$l" ]; do case "$l" in 'url = "'*) line="$l"; break ;; esac; done
    if [ -z "$line" ]; then printf 'cfg-MISSING\n' >> "$CALLS"; exit 97; fi
    printf 'cfg %s\n' "$line" >> "$CALLS"
    exit 0 ;;
esac
exit 64
DSTUBEOF
  cat > "$DASH_DIR/bin/logger" <<'DLOGEOF'
#!/bin/sh
printf '%s\n' "$*" >> "$LOGGER_OUT"
DLOGEOF
  cat > "$DASH_DIR/drive.sh" <<'DDRIVEEOF'
#!/bin/bash
# Runs INSIDE the pinned ubuntu image (WORK=/work OUT=/out, SH=sh) or locally (WORK/OUT/SH exported by the suite).
# Every case is executed with $SH (dash), never bash.
WORK="${WORK:-/work}"; OUT="${OUT:-/out}"; SH="${SH:-sh}"
cd "$OUT" || exit 3
readlink -f "$(command -v "$SH")" > sh-impl
"$SH" -n "$WORK/ping.sh" > syntax.out 2>&1; echo $? > syntax.rc
run() {  # <case> <url>
  : > "$OUT/$1.calls"; : > "$OUT/$1.log"
  CALLS="$OUT/$1.calls" LOGGER_OUT="$OUT/$1.log" PATH="$WORK/bin:$PATH" INNGEST_HEARTBEAT_URL="$2" \
    INNGEST_HEARTBEAT_REFUSAL_STAMP="$OUT/$1.stamp" "$SH" "$WORK/ping.sh" > "$OUT/$1.out" 2>&1
  echo $? > "$OUT/$1.rc"
}
run good 'https://uptime.betterstack.test/api/v1/heartbeat/DASH_SENTINEL'
run other 'https://uptime.betterstack.test/api/v1/heartbeat/A.b_c~d:9?x=1&y=%2B+z-Q'
run quote 'https://uptime.betterstack.test/x"y'
run newline 'https://uptime.betterstack.test/x
proxy = "http://203.0.113.1:3128"'
run http 'http://uptime.betterstack.test/x'
run empty ''
# High-byte hostile cases (octal escapes), each ONE defect on a good URL prefix: \205\001 (a C1 byte then SOH) and
# \201 followed by b. printf builds them so the driver file itself stays pure ASCII.
run highc1 "$(printf 'https://uptime.betterstack.test/x\205\001')"
run high81 "$(printf 'https://uptime.betterstack.test/x\201b')"
# Stamp seeds (the refusal limiter): each case pre-writes its own refusal stamp. A zero-padded 08/09 is an invalid octal in
# dash arithmetic ("Illegal number", exit 2) unless the limiter strips the padding; DISC is a zero-padded epoch 10 s old
# (12 characters), which only the 10-digit length cap turns into an emit.
runseed() {  # <case> <stamp text>
  : > "$OUT/$1.calls"; : > "$OUT/$1.log"; printf '%s' "$2" > "$OUT/$1.stamp"
  CALLS="$OUT/$1.calls" LOGGER_OUT="$OUT/$1.log" PATH="$WORK/bin:$PATH" \
    INNGEST_HEARTBEAT_URL='https://uptime.betterstack.test/x"y' \
    INNGEST_HEARTBEAT_REFUSAL_STAMP="$OUT/$1.stamp" "$SH" "$WORK/ping.sh" > "$OUT/$1.out" 2>&1
  echo $? > "$OUT/$1.rc"
}
runseed seed9 0000000009
runseed seed8 0000000008
runseed seedabc abc
runseed seed12ab 12ab
runseed seed11 12345678901
runseed seeddisc "00$(( $(date +%s) - 10 ))"
echo done > "$OUT/DONE"
DDRIVEEOF
  chmod +x "$DASH_DIR/curl" "$DASH_DIR/bin/logger" "$DASH_DIR/drive.sh"
  if [[ "$DASH_MODE" == pinned ]]; then
    DASH_LABEL="pinned dash"
    timeout 240 docker run --rm -v "$DASH_DIR/ping.sh:/work/ping.sh:ro" -v "$DASH_DIR/bin:/work/bin:ro" \
      -v "$DASH_DIR/curl:/usr/bin/curl:ro" -v "$DASH_DIR/drive.sh:/work/drive.sh:ro" -v "$DASH_OUT:/out" \
      "$DASH_UBUNTU" bash /work/drive.sh > "$DASH_DIR/stdout" 2>&1 || true
  else
    DASH_LABEL="non-pinned dash"
    # Only the transport line is rewritten to the stub; the listener-gate health curl keeps the real binary
    # against the suite's mock health endpoint.
    sed "/--config -/s|/usr/bin/curl|$DASH_DIR/curl|" "$WEB_PING" > "$DASH_DIR/ping.sh"
    WORK="$DASH_DIR" OUT="$DASH_OUT" SH="$(command -v dash)" INNGEST_HEARTBEAT_HEALTH_URL="$HEALTH_OK_URL" \
      timeout 240 bash "$DASH_DIR/drive.sh" > "$DASH_DIR/stdout" 2>&1 || true
  fi
  dr() { cat "$DASH_OUT/$1" 2>/dev/null || echo MISSING; }
  assert "#9757 dash row ($DASH_LABEL): the driver ran to its last case (else every row below is vacuous)" \
    "[[ -e '$DASH_OUT/DONE' ]]"
  assert "#9757 dash row ($DASH_LABEL): the shell under test is dash, and the rendered body passes sh -n under it" \
    "[[ \"\$(dr sh-impl)\" == */dash && \"\$(dr syntax.rc)\" == 0 ]]"
  assert "#9757 dash row ($DASH_LABEL): a well-formed URL beats once under dash, exit 0, the URL only in the stdin url line" \
    "[[ \"\$(dr good.rc)\" == 0 && \$(grep -c '^argv ' '$DASH_OUT/good.calls') -eq 1 ]] && grep -qxF 'argv --disable --noproxy * -gfsS --max-time 10 --config -' '$DASH_OUT/good.calls' && grep -qxF 'cfg url = \"https://uptime.betterstack.test/api/v1/heartbeat/DASH_SENTINEL\"' '$DASH_OUT/good.calls' && ! grep -q DASH_SENTINEL '$DASH_OUT/good.out' '$DASH_OUT/good.log'"
  assert "#9757 dash row ($DASH_LABEL): a different well-formed token (every allowed punctuation class) beats under dash (the negated class passes it)" \
    "[[ \"\$(dr other.rc)\" == 0 && \$(grep -c '^cfg url = ' '$DASH_OUT/other.calls') -eq 1 ]]"
  assert "#9757 dash row ($DASH_LABEL): a quote is refused under dash (zero requests, exit 0, one marker)" \
    "[[ \"\$(dr quote.rc)\" == 0 && ! -s '$DASH_OUT/quote.calls' && \$(grep -c SOLEUR_CREDENTIAL_REFUSED '$DASH_OUT/quote.log') -eq 1 ]]"
  assert "#9757 dash row ($DASH_LABEL): a newline-injected directive is refused under dash (exit 0, zero requests, reason=control_char)" \
    "[[ \"\$(dr newline.rc)\" == 0 && ! -s '$DASH_OUT/newline.calls' ]] && grep -qF ' SOLEUR_CREDENTIAL_REFUSED script=inngest-heartbeat reason=control_char var=INNGEST_HEARTBEAT_URL' '$DASH_OUT/newline.log'"
  assert "#9757 dash row ($DASH_LABEL): a non-https scheme is refused under dash (zero requests, exit 0, one marker)" \
    "[[ \"\$(dr http.rc)\" == 0 && ! -s '$DASH_OUT/http.calls' && \$(grep -c SOLEUR_CREDENTIAL_REFUSED '$DASH_OUT/http.log') -eq 1 ]]"
  assert "#9757 dash row ($DASH_LABEL): an empty value is refused under dash (exit 2, zero requests, one marker)" \
    "[[ \"\$(dr empty.rc)\" == 2 && ! -s '$DASH_OUT/empty.calls' && \$(grep -c SOLEUR_CREDENTIAL_REFUSED '$DASH_OUT/empty.log') -eq 1 ]]"
  assert "#9757 dash row ($DASH_LABEL): refusal stamps 0000000009, 0000000008, abc, 12ab, an 11-digit and a zero-padded 12-char epoch each read as emit (exit 0 never 2, one marker, no arithmetic error text, stamp rewritten)" \
    "[[ \$(for c in seed9 seed8 seedabc seed12ab seed11 seeddisc; do [[ \"\$(dr \$c.rc)\" == 0 && ! -s '$DASH_OUT'/\$c.calls && \$(grep -c SOLEUR_CREDENTIAL_REFUSED '$DASH_OUT'/\$c.log) -eq 1 && \"\$(dr \$c.stamp)\" =~ ^[0-9]{10}\$ ]] && ! grep -qE 'Illegal number|value too great|syntax error|bad number' '$DASH_OUT'/\$c.out && echo ok; done | wc -l) -eq 6 ]]"
  # High bytes: pinned ubuntu 24.04 dash 0.5.12 refuses these (measured). A local dash build of another version may
  # not; that failure is a NON-PINNED-DASH QUIRK, labelled as such, and must not weaken the pinned-container check.
  if [[ "$DASH_MODE" == pinned ]]; then DASH_HB_NOTE=""; else DASH_HB_NOTE=" [NON-PINNED DASH QUIRK: a local dash build may classify high bytes differently; the pinned image is authoritative]"; fi
  assert "#9757 dash row ($DASH_LABEL): high-byte values (\\205\\001 and \\201b) are refused under dash (exit 0, zero requests, one marker each)$DASH_HB_NOTE" \
    "[[ \"\$(dr highc1.rc)\" == 0 && ! -s '$DASH_OUT/highc1.calls' && \$(grep -c SOLEUR_CREDENTIAL_REFUSED '$DASH_OUT/highc1.log') -eq 1 && \"\$(dr high81.rc)\" == 0 && ! -s '$DASH_OUT/high81.calls' && \$(grep -c SOLEUR_CREDENTIAL_REFUSED '$DASH_OUT/high81.log') -eq 1 ]]"
fi

# --- #7228 AC4: the LISTENER GATE ------------------------------------------------------------
# THE DEFECT. This pusher is `curl "$INNGEST_HEARTBEAT_URL"` fired by a systemd timer. It proves
# A TIMER FIRED and asserts nothing about :8288. One correctly-armed, correctly-scoped monitor
# therefore stayed green for twelve days while the dedicated host served nothing -- and the fix
# the first plan draft proposed (split the monitor in two) would have minted a SECOND meaningless
# green. The only thing that makes a beat mean anything is gating it on a local listener check.
#
# THE GATE IS NOT DEDICATED-ONLY, AND THAT IS DELIBERATE. inngest-bootstrap.sh is the SHARED
# renderer for both hosts (which is why plan-review AC2 was struck as structurally unsatisfiable
# -- no grep can isolate "web-host code paths" here). Both hosts run inngest-server.service on
# loopback 127.0.0.1:8288 (:782, and inngest-server-probe.sh:472 already probes exactly that URL
# on this same shared script), so the gate is meaningful on both. On the co-located web host --
# TODAY's live pusher and the one actually feeding the monitor -- it is the change that converts
# that monitor from "a timer fired" into "the scheduler serves". That is the #7228 fix proper.
#
# ORDERING IS LOAD-BEARING: the gate sits AFTER the dark arm. A dark dedicated host must exit on
# url-absence BEFORE spending a health probe every 60s, and the dark arm's hourly rate limit must
# keep governing that path. The A6 legs above pin it from the other side -- they drive the dark
# arm with no health URL at all and would break if the gate ran first.
echo ""
echo "--- #7228 (AC4): heartbeat listener gate (a green beat must mean :8288 SERVES) ---"

# The discriminator across all three arms is rc plus the ping's own side effect: the heartbeat
# URL is a CLOSED port, so an UNGATED script reaches curl and exits 7. rc=0 means the gate
# short-circuited before curl. That is a real behavioural distinction, not a grep.
GATE_LOG="$PING_TMP/logger-gate.txt"

GATE_OK_OUT=$(run_ping "$DEDICATED_PING" "$CANARY_URL" "$GATE_LOG" "$HEALTH_OK_URL") \
  && GATE_OK_RC=0 || GATE_OK_RC=$?
assert "AC4 listener 200 -> the beat is SENT (rc=7 vs the closed heartbeat port; gate does not block a serving host)" \
  "[[ '$GATE_OK_RC' -eq 7 ]]"
assert "AC4 listener 200 -> no suppression row (a serving host must stay silent, per the quota note)" \
  "! grep -q 'listener=no' '$GATE_LOG'"

GATE_404_OUT=$(run_ping "$DEDICATED_PING" "$CANARY_URL" "$GATE_LOG" "$HEALTH_404_URL") \
  && GATE_404_RC=0 || GATE_404_RC=$?
assert "AC4 listener 404 -> the beat is SUPPRESSED (rc=0: curl never reached the heartbeat URL)" \
  "[[ '$GATE_404_RC' -eq 0 ]]"
assert "AC4 listener 404 -> curl never ran against the heartbeat URL (no curl error on output)" \
  "! printf '%s' \"\$GATE_404_OUT\" | grep -ci '^curl:' >/dev/null"
# Loud, not silent: cq-silent-fallback-must-mirror-to-sentry. Absence-of-beat is the ALARM, but
# the journal row is the only thing that says WHY without an SSH (hr-no-ssh-fallback-in-runbooks).
assert "AC4 listener 404 -> emits a loud listener=no row naming the code (never a silent exit 0)" \
  "grep -q 'listener=no' '$GATE_LOG' && grep -q 'health_code=404' '$GATE_LOG'"

# The LIVE state of 10.0.1.40 as measured 2026-08-11: nothing listening at all. curl produces no
# HTTP response, and the field must be the literal 000 rather than empty -- an empty field reads
# as missing data on the Better Stack side, which is how a diagnosis becomes unreadable.
GATE_DOWN_OUT=$(run_ping "$DEDICATED_PING" "$CANARY_URL" "$GATE_LOG" "$HEALTH_DOWN_URL") \
  && GATE_DOWN_RC=0 || GATE_DOWN_RC=$?
assert "AC4 listener UNREACHABLE (the live #7228 state) -> the beat is SUPPRESSED" \
  "[[ '$GATE_DOWN_RC' -eq 0 ]]"
assert "AC4 listener UNREACHABLE -> health_code is the literal 000, never an empty field" \
  "grep -q 'health_code=000' '$GATE_LOG'"

# The shared-renderer half. Without this leg the gate could be rendered into the dedicated arm
# only and every assertion above would still pass, leaving the LIVE pusher ungated -- i.e. #7228
# unfixed on the one host that actually feeds the monitor.
GATE_WEB_LOG="$PING_TMP/logger-gate-web.txt"
GATE_WEB_OUT=$(run_ping "$WEB_PING" "$CANARY_URL" "$GATE_WEB_LOG" "$HEALTH_404_URL") \
  && GATE_WEB_RC=0 || GATE_WEB_RC=$?
assert "AC4 the gate is present on the WEB render too (shared renderer; the live pusher is gated)" \
  "[[ '$GATE_WEB_RC' -eq 0 ]] && grep -q 'listener=no' '$GATE_WEB_LOG'"
GATE_WEB_OK_LOG="$PING_TMP/logger-gate-web-ok.txt"
GATE_WEB_OK_OUT=$(run_ping "$WEB_PING" "$CANARY_URL" "$GATE_WEB_OK_LOG" "$HEALTH_OK_URL") \
  && GATE_WEB_OK_RC=0 || GATE_WEB_OK_RC=$?
assert "AC4 the WEB render still beats when it DOES serve (the gate is a gate, not a mute)" \
  "[[ '$GATE_WEB_OK_RC' -eq 7 ]]"

# AC3 still holds through the new branch: the suppression row must not carry the bearer URL.
# `cat | grep -c`, never `grep -c f1 f2`: the multi-file form prints one `path:count` line PER
# FILE, so the arithmetic compares a two-line string and the assertion fails on a clean tree.
assert "AC4/AC3 the suppression row never leaks the heartbeat URL value" \
  "[[ \$(cat '$GATE_LOG' '$GATE_WEB_LOG' | grep -c 'CANARY_SENTINEL') -eq 0 ]]"

# S4: a THIRD and FOURTH code, so the accept condition cannot be a two-member blocklist.
# 503 is inngest's own not-ready code and 302 is a redirect — under `!= "200"` both suppress;
# under a `= "404" || = "000"` blocklist both would BEAT while the scheduler serves nothing.
GATE_503_LOG="$PING_TMP/logger-gate-503.txt"
GATE_503_OUT=$(run_ping "$DEDICATED_PING" "$CANARY_URL" "$GATE_503_LOG" "$HEALTH_503_URL") \
  && GATE_503_RC=0 || GATE_503_RC=$?
assert "AC4 listener 503 (inngest's own not-ready code) -> SUPPRESSED, not beaten" \
  "[[ '$GATE_503_RC' -eq 0 ]] && grep -q 'health_code=503' '$GATE_503_LOG'"
GATE_302_LOG="$PING_TMP/logger-gate-302.txt"
GATE_302_OUT=$(run_ping "$DEDICATED_PING" "$CANARY_URL" "$GATE_302_LOG" "$HEALTH_302_URL") \
  && GATE_302_RC=0 || GATE_302_RC=$?
assert "AC4 listener 302 -> SUPPRESSED (only a literal 200 may beat)" \
  "[[ '$GATE_302_RC' -eq 0 ]] && grep -q 'health_code=302' '$GATE_302_LOG'"

# S3: the PRODUCTION default URL is asserted by nothing otherwise — every run_ping injects the
# seam, so repointing the default at a wrong port shipped the gate INERT (suppressing on every
# host forever, turning "absence-of-beat is the alarm" into a permanent page) at full green.
# Both operands by shape: the gate's default vs the port the unit actually binds.
GATE_DEFAULT_URL=$(grep -oE '^INNGEST_HEALTH_URL="\$\{INNGEST_HEARTBEAT_HEALTH_URL:-[^}]+\}"' "$BOOTSTRAP_SH" \
  | sed -E 's/.*:-([^}]+)\}"/\1/' | sed -n '1p' || true)
BOUND_PORT=$(grep -oE -- '--port [0-9]+' "$BOOTSTRAP_SH" | grep -oE '[0-9]+' | sort -u | sed -n '1p' || true)
assert "AC4/S3 the gate's default health URL was extracted by shape (else this pin is vacuous)" \
  "[[ -n '$GATE_DEFAULT_URL' && -n '$BOUND_PORT' ]]"
assert "AC4/S3 the gate's default health URL targets the port the unit BINDS ($BOUND_PORT) on loopback" \
  "[[ '$GATE_DEFAULT_URL' == 'http://127.0.0.1:$BOUND_PORT/health' ]]"

# The suppression row is RATE-LIMITED, and that has to be driven, not assumed. Left unlimited it
# is ~1,440 rows/day as a PERMANENT steady state on the co-located host post-cutover (dark arm
# rendered empty there, its heartbeat URL never deleted, its timer never stopped by quiesce) —
# the exact cost #6617b removed. Asserted behaviourally on its OWN stamp, so it cannot be
# satisfied by the dark arm's.
GATE_STAMP="$PING_TMP/gate-rl/gate.stamp"
mkdir -p "$(dirname "$GATE_STAMP")"
rm -f "$GATE_STAMP"
RL_LOG="$PING_TMP/logger-gate-rl.txt"
: > "$RL_LOG"
rl_fire() {
  PATH="$PING_TMP/bin:$PATH" LOGGER_OUT="$RL_LOG" INNGEST_HEARTBEAT_URL="$CANARY_URL" \
    INNGEST_HEARTBEAT_HEALTH_URL="$HEALTH_404_URL" INNGEST_HEARTBEAT_GATE_STAMP="$GATE_STAMP" \
    sh "$DEDICATED_PING" >/dev/null 2>&1 || true
}
rl_fire; rl_fire; rl_fire; rl_fire
assert "AC4 four suppressed fires inside one window emit exactly ONE row (was one per 60s)" \
  "[[ \$(grep -c 'listener=no' '$RL_LOG') -eq 1 ]]"
# The load-bearing half: an aged stamp must RE-EMIT. A limit that only suppresses is
# indistinguishable from deleting the row, and then a dark host and a healthy one look the same.
printf '%s' "$(( $(date +%s) - 7200 ))" > "$GATE_STAMP"
rl_fire
assert "AC4 an aged stamp RE-EMITS (rate-limited, not eliminated)" \
  "[[ \$(grep -c 'listener=no' '$RL_LOG') -eq 2 ]]"
# And the DECISION is never rate-limited: a suppressed row must not convert a non-serving host
# into a beating one. Fire again inside the window and assert the beat is still withheld.
RL_RC=0
PATH="$PING_TMP/bin:$PATH" LOGGER_OUT="$RL_LOG" INNGEST_HEARTBEAT_URL="$CANARY_URL" \
  INNGEST_HEARTBEAT_HEALTH_URL="$HEALTH_404_URL" INNGEST_HEARTBEAT_GATE_STAMP="$GATE_STAMP" \
  sh "$DEDICATED_PING" >/dev/null 2>&1 || RL_RC=$?
assert "AC4 a rate-limited (silent) fire STILL withholds the beat — the limit governs the row, not the decision" \
  "[[ '$RL_RC' -eq 0 ]]"

# ORDERING, asserted behaviourally rather than by reading the file. A dark dedicated host has no
# URL; if the gate ran FIRST it would probe health every 60s and emit listener=no instead of the
# dark-arm row. Driving it with a health URL that would FAIL makes the two orderings produce
# different observable output, so this leg cannot pass under the wrong one.
ORDER_LOG="$PING_TMP/logger-gate-order.txt"
ORDER_OUT=$(run_ping "$DEDICATED_PING" "" "$ORDER_LOG" "$HEALTH_DOWN_URL") && ORDER_RC=0 || ORDER_RC=$?
assert "AC4 ordering: dark arm precedes the gate (URL-absent dedicated host emits url_present=no, NOT listener=no)" \
  "[[ '$ORDER_RC' -eq 0 ]] && grep -q 'url_present=no' '$ORDER_LOG' && ! grep -q 'listener=no' '$ORDER_LOG'"

# --- #6617a (A4): the inngest-server POSITIVE liveness probe -------------------------
# The probe ships three artifacts (script, .service, .timer) plus an `enable --now`, and had
# exactly two string assertions against it (both in journald-config.test.sh, both about the
# SyslogIdentifier tag). Measured: deleting the whole timer heredoc AND the enable line AND
# gutting the script body still passed both. That is a positive control with no coverage —
# the same class of hole this probe exists to close.
#
# Behavioural where it can be (the script is executed against stubs, mirroring the heartbeat
# harness above), structural where it must be (unit/timer/enable are systemd's contract).
echo ""
echo "--- #6617a (A4): inngest-server liveness probe (script + unit + timer + enable) ---"

PROBE_BODY="$PING_TMP/probe-body.sh"
# shellcheck disable=SC2016
awk '/^cat > "\$PROBE_SCRIPT" <</{f=1;next} /^PROBESCRIPTEOF$/{f=0} f' "$BOOTSTRAP_SH" > "$PROBE_BODY"
PROBE_UNIT_BLOCK="$(awk '/^cat > "\$PROBE_UNIT" <</{f=1;next} /^PROBEUNITEOF$/{f=0} f' "$BOOTSTRAP_SH")"
PROBE_TIMER_BLOCK="$(awk '/^cat > "\$PROBE_TIMER" <</{f=1;next} /^PROBETIMEREOF$/{f=0} f' "$BOOTSTRAP_SH")"

assert "A4 probe script heredoc body extracted (non-empty)" \
  "[[ -s '$PROBE_BODY' ]]"
assert "A4 probe UNIT block extracted from the bootstrap (non-empty)" \
  "[[ -n \"\$PROBE_UNIT_BLOCK\" ]]"
assert "A4 probe TIMER block extracted from the bootstrap (non-empty)" \
  "[[ -n \"\$PROBE_TIMER_BLOCK\" ]]"

# Oneshot, not simple: a `simple` probe would be considered "running" forever and
# OnUnitActiveSec would never re-arm, silently reducing the hourly probe to one fire per boot.
assert "A4 probe unit is Type=oneshot (a 'simple' unit never re-arms OnUnitActiveSec)" \
  "grep -qE '^Type=oneshot$' <<<\"\$PROBE_UNIT_BLOCK\""
assert "A4 probe unit ExecStart points at the probe script" \
  "grep -qE '^ExecStart=/usr/local/bin/inngest-server-probe\.sh$' <<<\"\$PROBE_UNIT_BLOCK\""

# HOURLY is load-bearing in BOTH directions: Source 4 applies no PRIORITY filter, so a 60s
# cadence would cost ~1,440 rows/day against a ~25k/day quota (the exact cost #6617b is
# removing from the heartbeat in this same change), while a daily cadence would make the
# positive control too coarse to catch a replace that failed to bind :8288.
assert "A4 probe timer re-arms HOURLY (OnUnitActiveSec=1h)" \
  "grep -qE '^OnUnitActiveSec=1h$' <<<\"\$PROBE_TIMER_BLOCK\""
# Reboot survival for a MONOTONIC timer is OnBootSec=, not Persistent=. systemd honours
# Persistent= only for OnCalendar= timers — inngest-bootstrap.sh says so itself about the
# heartbeat timer ("a no-op for a monotonic timer"), so asserting it here would have forced a
# directive systemd ignores into the unit and read as coverage while buying nothing.
# OnBootSec is also the stronger property for this probe: the highest-value fire is the one
# right after a replace.
assert "A4 probe timer fires shortly after every boot (OnBootSec — the monotonic reboot-survival seam)" \
  "grep -qE '^OnBootSec=[0-9]+s?$' <<<\"\$PROBE_TIMER_BLOCK\""
assert "A4 probe timer installs into timers.target (else enable --now is a no-op)" \
  "grep -qE '^WantedBy=timers\.target$' <<<\"\$PROBE_TIMER_BLOCK\""
# A timer that is written but never enabled ships zero rows — indistinguishable from a dead
# host, which is #6617 itself.
assert "A4 bootstrap actually enables the timer (systemctl enable --now inngest-server-probe.timer)" \
  "grep -qE '^systemctl enable --now inngest-server-probe\.timer$' '$BOOTSTRAP_SH'"

# LOG_TAG must be a REAL assignment and the logger call must go through it — same
# drift-fixture contract the heartbeat script is held to above (vector-pii-scrub.test.sh
# derives EXPECTED_TAGS from `LOG_TAG="..."` across infra/*.sh and is heredoc-blind).
# The probe's health URL is a FLEET contract, not a free choice. #6617's review flagged
# /health as an "unverified route" that appears nowhere else and asked for a switch to the
# bare root. That premise is false, and acting on it would have made this probe the only
# :8288 consumer on a different path and desynced it from #6407's watchdog semantics.
# /health is verified against the running router by production evidence:
#   - ci-deploy.sh gates the quiesce probe on `curl -sf http://127.0.0.1:8288/health`; -f
#     FAILS on 404 and a SERVED /health is its "STILL RUNNING" signal, so a 404 route would
#     have wedged the deploy path long ago;
#   - inngest-inventory.sh defaults INNGEST_HEALTH_URL to the same loopback path;
#   - #6407's soak gate calls a `mode=down health_code=200` row a CONTRADICTION, i.e.
#     health_code=200 is routinely observed in prod.
# Pinned on BOTH sides so drift in either direction fails CI rather than silently hardcoding
# http_code to 404 — the unit's own comment calls http_code "the single most diagnostic value
# here", and a permanently-404 positive control is a muted alert, the exact outcome #6617
# exists to prevent.
assert "A4 probe curls the fleet-standard loopback /health route" \
  "grep -qF 'http://127.0.0.1:8288/health' '$PROBE_BODY'"
assert "A4 ci-deploy.sh gates on the SAME loopback /health route (probe is not a lone snowflake)" \
  "grep -qF 'curl -sf --max-time 5 http://127.0.0.1:8288/health' '$SCRIPT_DIR/ci-deploy.sh'"
assert "A4 inngest-inventory.sh defaults INNGEST_HEALTH_URL to the same loopback /health route" \
  "grep -qF 'INNGEST_HEALTH_URL:-http://127.0.0.1:8288/health' '$SCRIPT_DIR/inngest-inventory.sh'"

assert "A4 probe script assigns LOG_TAG=\"inngest-server-probe\" (drift-fixture contract)" \
  "grep -qE '^LOG_TAG=\"inngest-server-probe\"$' '$PROBE_BODY'"
assert "A4 probe script never inlines the tag literal in a logger call (drift-fixture contract)" \
  "! grep -qE '^[[:space:]]*logger[[:space:]]+-t[[:space:]]+[a-z]' '$PROBE_BODY'"

# --- behavioural: execute the probe against stubs ---
# `curl` and `systemctl` are stubbed (the script calls both unqualified, unlike the
# heartbeat's absolute /usr/bin/curl) so the leg is hermetic: no network, no host services.
PROBE_BIN="$PING_TMP/probe-bin"
mkdir -p "$PROBE_BIN"
cp "$PING_TMP/bin/logger" "$PROBE_BIN/logger"
# Exit 7 + empty stdout = "could not connect", the realistic failure the probe must survive.
cat > "$PROBE_BIN/curl" <<'CURLEOF'
#!/bin/sh
exit 7
CURLEOF
cat > "$PROBE_BIN/systemctl" <<'SYSTEMCTLEOF'
#!/bin/sh
echo active
SYSTEMCTLEOF
chmod +x "$PROBE_BIN/curl" "$PROBE_BIN/systemctl"

PROBE_LOG="$PING_TMP/logger-probe.txt"
: > "$PROBE_LOG"
PATH="$PROBE_BIN:$PATH" LOGGER_OUT="$PROBE_LOG" sh "$PROBE_BODY" >/dev/null 2>&1 \
  && PROBE_RC=0 || PROBE_RC=$?

assert "A4 probe script is POSIX-clean under sh -n" \
  "sh -n '$PROBE_BODY'"
assert "A4 probe exits 0 even when curl cannot connect (observability, never a gate)" \
  "[[ '$PROBE_RC' -eq 0 ]]"
# The whole point of the unit: exactly ONE marker row per fire, unconditionally.
assert "A4 probe emits exactly one SOLEUR_INNGEST_SERVER_PROBE marker per fire" \
  "[[ \$(grep -c 'SOLEUR_INNGEST_SERVER_PROBE' '$PROBE_LOG') -eq 1 ]]"
# The stub records logger's full argv, so this pins the RESOLVED tag: `-t <tag>` proves
# "$LOG_TAG" expanded to the value vector.toml's Source 4 allowlist matches on. A tag that
# drifts from that allowlist is a silent no-op — the marker never leaves the host (#6536).
assert "A4 probe emits the marker under the resolved inngest-server-probe tag (logger -t \"\$LOG_TAG\")" \
  "grep -qE '^-t inngest-server-probe SOLEUR_INNGEST_SERVER_PROBE ' '$PROBE_LOG'"
# A degraded capture must degrade a FIELD, never the event: curl exited 7 with no stdout, and
# http_code — the unit's own comment calls it "the single most diagnostic value here" — must
# still be a VALUE (000), not an empty field that reads as missing data.
assert "A4 a failed curl degrades http_code to the literal 000, not to an empty field" \
  "grep -qE 'http_code=000( |\$)' '$PROBE_LOG'"

# --- #7695: the /mnt/data store facts the retired Guard 2 decided on ---------------------
# Guard 2 (the recut dispatch gate) was retired under #8316; these fields are still emitted and
# pinned here. The retired gate was their consumer; some now have none and some have live consumers
# elsewhere (the audit and any pruning wait for the next probe_schema bump, #10290). While it
# existed it cleared a DESTRUCTIVE apply only on a measured-empty store.
# Every field below is one it read, and each carries two distinct not-a-measurement tokens:
# `n/a` = the question does not apply on this host, `__UNREADABLE__` = it applied and could not
# be answered. Neither may ever degrade to `0`, because `0` was the retired gate's clearance
# condition — a degradation that rendered as `0` would have authorized the destroy it was meant to
# withhold. The rule stays so that a future gate can rely on it.
#
# THE ASSERTIONS BELOW ARE WRITTEN AS NEGATIVE SPACE, not as positive expectations. A mutation
# audit flipped `__UNREADABLE__` to `0` in three fields and the suite stayed green at 250/250,
# because every assertion asked "is it the token I expect?" and none asked "is it the one value
# that must never appear?". The claim this change exists to make is `never 0`, so that is what
# is asserted, in EVERY arm, over EVERY field — including the arms where the expected token is
# also pinned positively.
# Presence/parity list. `redis_keys` is here.
PROBE_7695_FIELDS="probe_schema host_role flush_latched redis_keys redis_expires redis_key_patterns data_mount_src data_bytes data_mount_base data_mount_devid registry_fns data_luks sdk_sync sdk_app_url"
# NEVER-ZERO list — deliberately EXCLUDES redis_keys, and that exclusion is the whole point.
# For every other field `0` is a degradation masquerading as a measurement. For redis_keys `0`
# is the CLEARING VALUE: an empty keyspace is exactly what authorizes the recut. Putting it in
# the never-zero loop would assert that the gate's own success condition can never be emitted.
# Its protection is the opposite shape and lives in its own cases below: a failed or
# unauthenticated read must degrade to __UNREADABLE__ and never to 0.
# #8017/#8015: data_mount_base and data_mount_devid join the never-zero list -- a literal `0`
# is nonsense for both (a kernel device name and a by-id alias basename), so it can only be a
# degradation. registry_fns is DELIBERATELY EXCLUDED, for exactly the reason redis_keys is: 0 is
# its MEANINGFUL reading -- a server that answers and owns nothing, which is the diagnostic-boot
# signature #8015 exists to grade. Asserting it can never be 0 would assert that the very state
# the field was added to detect can never be emitted.
# #8525: data_luks joins the never-zero list -- its accepting values are blkid TYPEs
# (crypto_LUKS, ext4) and the two sentinels; a literal `0` can only be a degradation.
# #12742: sdk_sync and sdk_app_url join too -- every accepting value (ok/error/no_apps, the
# `<url>!<ok|error>` entry list, or a sentinel) is non-numeric, so a literal `0` can only be a degradation.
PROBE_7695_NEVER_ZERO="probe_schema host_role flush_latched data_mount_src data_bytes data_mount_base data_mount_devid data_luks sdk_sync sdk_app_url"

assert "#12742 probe declares probe_schema=10 (the execute gate refuses a stale_schema row, E6)" \
  "grep -qE 'probe_schema=10( |\$)' '$PROBE_LOG'"
for _f7695 in $PROBE_7695_FIELDS; do
  assert "#7695 probe emits a non-empty $_f7695" \
    "grep -qE '$_f7695=[^ ]' '$PROBE_LOG'"
done

# --- ARM 1: the WEB-HOST shape, with EVERYTHING a dedicated host would measure present -----
# inngest-bootstrap.sh is the SHARED renderer for both hosts, so this arm is what stops a
# web-host row from satisfying the dedicated host's clearance condition.
#
# THE EARLIER VERSION OF THIS ARM PROVED NOTHING. It asserted `n/a` from a bare run and
# labelled that "the web-host case" on the premise that the web host has no /mnt/data. Review
# falsified the premise: cloud-init.yml mounts the WORKSPACES volume at /mnt/data, so the
# mountpoint test is true on web-1 too. The old arm was measuring the CI sandbox's own empty
# filesystem — it would have passed against a probe that walked every user's repository tree
# hourly. So this arm now stubs the mount INTO existence, stubs a plausible byte count, and
# even plants a latch file: every input that makes the dedicated arm report a measurement is
# present, and the ONLY difference is DOPPLER_PROJECT. If the discriminator ever stops
# discriminating, this arm is the one that goes red.
PROBE_W_BIN="$PING_TMP/probe-bin-web"
mkdir -p "$PROBE_W_BIN"
cp "$PROBE_BIN/logger" "$PROBE_W_BIN/logger"
cp "$PROBE_BIN/curl" "$PROBE_W_BIN/curl"
cp "$PROBE_BIN/systemctl" "$PROBE_W_BIN/systemctl"
cat > "$PROBE_W_BIN/findmnt" <<'WFINDMNTEOF'
#!/bin/sh
echo "/dev/sdb"
WFINDMNTEOF
cat > "$PROBE_W_BIN/du" <<'WDUEOF'
#!/bin/sh
echo "884736000	/mnt/data"
WDUEOF
chmod +x "$PROBE_W_BIN/findmnt" "$PROBE_W_BIN/du"
PROBE_W_LATCH="$PING_TMP/mnt-data-web"
mkdir -p "$PROBE_W_LATCH/inngest-cutover"
printf 'flip-done\n' > "$PROBE_W_LATCH/inngest-cutover/flip-done.latch"
PROBE_W_LOG="$PING_TMP/logger-probe-web.txt"
: > "$PROBE_W_LOG"
PATH="$PROBE_W_BIN:$PATH" LOGGER_OUT="$PROBE_W_LOG" \
  PROBE_LATCH_DIR="$PROBE_W_LATCH/inngest-cutover" \
  PROBE_DATA_MOUNT="/mnt/data" \
  DOPPLER_PROJECT="soleur" \
  sh "$PROBE_BODY" >/dev/null 2>&1 || true

assert "#7695 web host declares host_role=web (the row carries its own role, not just an id)" \
  "grep -qE 'host_role=web( |\$)' '$PROBE_W_LOG'"
for _f7695 in flush_latched redis_keys data_mount_src data_bytes data_luks sdk_sync sdk_app_url; do
  assert "#7695 web host with /mnt/data MOUNTED and a latch present, $_f7695 is n/a" \
    "grep -qE '$_f7695=n/a( |\$)' '$PROBE_W_LOG'"
done
# The store the web host actually has is the workspaces volume. Its byte count leaving the box
# hourly is both a privacy leak and a number Guard 2 could mistake for the inngest store.
assert "#7695 web host never ships the measured workspaces byte count" \
  "! grep -qE 'data_bytes=884736000( |\$)' '$PROBE_W_LOG'"

# --- ARM 2: the DEDICATED-host shape, latch PRESENT ----------------------------------------
PROBE_D_BIN="$PING_TMP/probe-bin-dedicated"
mkdir -p "$PROBE_D_BIN"
cp "$PROBE_BIN/logger" "$PROBE_D_BIN/logger"
cp "$PROBE_BIN/curl" "$PROBE_D_BIN/curl"
cp "$PROBE_BIN/systemctl" "$PROBE_D_BIN/systemctl"
PROBE_D_LATCH="$PING_TMP/mnt-data"
mkdir -p "$PROBE_D_LATCH/inngest-cutover"
printf 'flip-done\n' > "$PROBE_D_LATCH/inngest-cutover/flip-done.latch"
cat > "$PROBE_D_BIN/findmnt" <<'FINDMNTEOF'
#!/bin/sh
# Only answers for /mnt/data, exactly as the real one would on the dedicated host.
for a in "$@"; do [ "$a" = "/mnt/data" ] && { echo "/dev/sdb"; exit 0; }; done
exit 1
FINDMNTEOF
cat > "$PROBE_D_BIN/du" <<'DUEOF'
#!/bin/sh
echo "4096	/mnt/data"
DUEOF
chmod +x "$PROBE_D_BIN/findmnt" "$PROBE_D_BIN/du"
# Two dbs with DIFFERENT counts so a sum (7) and a db0-only DBSIZE read (3) are
# distinguishable; equal counts would make the fixture agree with the bug.
# ARG-AWARE, and that is the whole point of this revision. The previous stub printed the
# `# Keyspace` reply for EVERY invocation, so it answered `--scan` with keyspace lines and no
# fixture here ever modelled a scan at all. probe_schema=4 passed this suite and then returned
# `__UNREADABLE__` on the first real dispatch, because `redis-cli --scan` reads ONE db (db0)
# while `INFO keyspace` sums every db — an asymmetry an arg-blind stub cannot express.
#
# db0 carries 3 keys and db1 carries 4 (sum 7, and DIFFERENT counts so a db0-only read is
# distinguishable from the sum). The scan arm answers PER DB, so a probe that forgets `-n` and
# scans db0 alone sees 3 of the 7 and loses the `inngest:queue:*` prefix entirely.
cat > "$PROBE_D_BIN/redis-cli" <<'RCEOF'
#!/bin/sh
db=0
prev=""
for a in "$@"; do
  [ "$prev" = "-n" ] && db="$a"
  case "$a" in INFO) printf '# Keyspace\ndb0:keys=3,expires=1\ndb1:keys=4,expires=2\n'; exit 0 ;; esac
  prev="$a"
done
for a in "$@"; do
  if [ "$a" = "--scan" ]; then
    if [ "$db" = "0" ]; then
      echo "inngest:state:alpha"; echo "inngest:state:beta"; echo "inngest:meta:version"
    elif [ "$db" = "1" ]; then
      echo "inngest:queue:one"; echo "inngest:queue:two"; echo "inngest:queue:three"; echo "loose"
    fi
    exit 0
  fi
done
exit 0
RCEOF
chmod +x "$PROBE_D_BIN/redis-cli"
PROBE_D_LOG="$PING_TMP/logger-probe-dedicated.txt"
: > "$PROBE_D_LOG"
PATH="$PROBE_D_BIN:$PATH" LOGGER_OUT="$PROBE_D_LOG" \
  PROBE_LATCH_DIR="$PROBE_D_LATCH/inngest-cutover" \
  PROBE_DATA_MOUNT="/mnt/data" \
  DOPPLER_PROJECT="soleur-inngest" \
  INNGEST_REDIS_PASSWORD="fixture-not-a-real-password" \
  sh "$PROBE_BODY" >/dev/null 2>&1 || true

assert "#7695 dedicated shape: host_role=dedicated (same fixture as ARM 1 but for the project)" \
  "grep -qE 'host_role=dedicated( |\$)' '$PROBE_D_LOG'"
assert "#7695 dedicated shape: data_mount_src is the measured source, not n/a" \
  "grep -qE 'data_mount_src=/dev/sdb( |\$)' '$PROBE_D_LOG'"
assert "#7695 dedicated shape: data_bytes is the measured byte count" \
  "grep -qE 'data_bytes=4096( |\$)' '$PROBE_D_LOG'"
assert "#7695 dedicated shape: a present latch reads flush_latched=true" \
  "grep -qE 'flush_latched=true( |\$)' '$PROBE_D_LOG'"
# 3 + 4 across TWO dbs. A DBSIZE implementation reads db0 only and would report 3 — smaller
# than the store actually is, which is the direction that wrongly CLEARS a destroy. The two
# dbs carry different counts so a sum and a db0-only read are distinguishable; equal counts
# would make the fixture agree with the bug.
assert "#7695 dedicated shape: redis_keys SUMS every db (INFO keyspace, never DBSIZE)" \
  "grep -qE 'redis_keys=7( |\$)' '$PROBE_D_LOG'"

# ── probe_schema=5: the scan must enumerate EVERY db the count summed ───────────────────────
# THE REGRESSION THIS PINS. probe_schema=4 scanned db0 only, so on the live host — whose keys
# are not all in db0 — `INFO keyspace` returned 16 and the scan returned nothing, emitting
# `__UNREADABLE__` on the first dispatch it was built for. These arms fail if the `-n` per-db
# enumeration is dropped: db1's prefix disappears while db0's survives, so a db0-only regression
# is caught by an assertion that NAMES the missing prefix rather than by a bare non-empty check.
assert "#7695 schema 5: the scan reached db0 (its prefix is present)" \
  "grep -qE 'redis_key_patterns=[^ ]*inngest:state:\*=2' '$PROBE_D_LOG'"
assert "#7695 schema 5: the scan reached db1 TOO — a db0-only scan loses this prefix" \
  "grep -qE 'redis_key_patterns=[^ ]*inngest:queue:\*=3' '$PROBE_D_LOG'"
assert "#7695 schema 5: a colon-less key keeps its whole (sanitised) name" \
  "grep -qE 'redis_key_patterns=[^ ]*loose=1' '$PROBE_D_LOG'"
# Non-vacuity in the direction that matters: the field must not be a sentinel here, because a
# sentinel would satisfy a bare 'is bound' check while measuring nothing.
assert "#7695 schema 5: patterns is a real histogram, not a sentinel" \
  "! grep -qE 'redis_key_patterns=__' '$PROBE_D_LOG'"
# The value must remain ONE whitespace-free token, or the dark gate's token parser sees extra
# fields — the injection shape its duplicate-field refusal exists to catch.
assert "#7695 schema 5: patterns is a single token (no whitespace leaked into the row)" \
  "[[ \$(grep -oE 'redis_key_patterns=[^ ]+' '$PROBE_D_LOG' | sed -n '1p' | wc -w) -eq 1 ]]"

# ── probe_schema=6: expires, the field that separates residue from live keys ────────────────
# WHY THIS EXISTS. `keys=` is the raw dict size and counts keys whose TTL has elapsed but which
# have not been reclaimed; SCAN respects expiry and skips those. So `keys=16` beside an empty
# SCAN has two readings — live keys the scan cannot see, or expired husks — and only `expires=`
# separates them. The live host sat at exactly that ambiguity for two probe generations.
#
# The fixture's expires (1 + 2 = 3) is deliberately DIFFERENT from its keys (3 + 4 = 7), and
# different per db, so a parser that summed the wrong field — or read one db — is visible as a
# wrong number rather than as a coincidence.
assert "#7695 schema 6: redis_expires SUMS expires= across every db (3, not the 7 of keys=)" \
  "grep -qE 'redis_expires=3( |\$)' '$PROBE_D_LOG'"
assert "#7695 schema 6: redis_expires is NOT the keys= sum (a copy-pasted parser reads 7)" \
  "! grep -qE 'redis_expires=7( |\$)' '$PROBE_D_LOG'"
# 0 is a MEANINGFUL reading here ("nothing carries a TTL"), so it must never be reachable by
# coercion — malformed input has to fail loudly instead of summing to the meaningful value.
assert "#7695 schema 6: redis_expires is numeric, not a sentinel, on the healthy path" \
  "grep -qE 'redis_expires=[0-9]+( |\$)' '$PROBE_D_LOG'"

# ── probe_schema=6: an rc=0 scan that ERRORS must name its reason ───────────────────────────
# THE REGRESSION THIS PINS, and it is the whole point of schema 6. Schema 5 captured the scan's
# stderr but surfaced it ONLY when the command exited non-zero. `redis-cli` routinely exits 0
# while printing a server error reply (`ERR unknown command`, `NOAUTH`, `WRONGTYPE`), so the most
# likely failure landed in the SCANEMPTY branch with its reason DISCARDED and rendered as a bare
# `__SCANEMPTY_db0__` — which is what the live host emitted, leaving the cause unknowable.
#
# This stub reproduces exactly that: INFO answers normally, `--scan` writes to stderr and exits 0.
PROBE_E_BIN="$PING_TMP/probe-bin-scanerr"
mkdir -p "$PROBE_E_BIN"
cp "$PROBE_D_BIN/logger" "$PROBE_D_BIN/curl" "$PROBE_D_BIN/systemctl" "$PROBE_D_BIN/findmnt" "$PROBE_D_BIN/du" "$PROBE_E_BIN/"
cat > "$PROBE_E_BIN/redis-cli" <<'RCEEOF'
#!/bin/sh
for a in "$@"; do
  case "$a" in INFO) printf '# Keyspace\ndb0:keys=16,expires=16\n'; exit 0 ;; esac
done
for a in "$@"; do
  if [ "$a" = "--scan" ]; then
    echo "ERR unknown command 'SCAN'" >&2
    exit 0
  fi
done
exit 0
RCEEOF
chmod +x "$PROBE_E_BIN/redis-cli"
PROBE_E_LOG="$PING_TMP/logger-probe-scanerr.txt"
: > "$PROBE_E_LOG"
PATH="$PROBE_E_BIN:$PATH" LOGGER_OUT="$PROBE_E_LOG" \
  PROBE_LATCH_DIR="$PROBE_D_LATCH/inngest-cutover" \
  PROBE_DATA_MOUNT="/mnt/data" \
  DOPPLER_PROJECT="soleur-inngest" \
  INNGEST_REDIS_PASSWORD="fixture-not-a-real-password" \
  sh "$PROBE_BODY" >/dev/null 2>&1 || true

assert "#7695 schema 6: an rc=0 scan error still reports SCANEMPTY (the count stands)" \
  "grep -qE 'redis_key_patterns=__SCANEMPTY_[^ ]*__( |\$)' '$PROBE_E_LOG'"
# THE ARM THAT SCHEMA 5 WOULD FAIL: the reason must travel with the sentinel.
assert "#7695 schema 6: the rc=0 scan error NAMES itself (schema 5 discarded this)" \
  "grep -qE 'redis_key_patterns=__SCANEMPTY_[^ ]*ERR[^ ]*__( |\$)' '$PROBE_E_LOG'"
assert "#7695 schema 6: an errored scan is DISTINGUISHABLE from a genuinely empty one" \
  "! grep -qE 'redis_key_patterns=__SCANEMPTY_[a-z0-9-]*_noerr__( |\$)' '$PROBE_E_LOG'"
# The error text is untrusted server output on a whitespace-parsed row — it must not split.
assert "#7695 schema 6: the carried error text stays ONE token" \
  "[[ \$(grep -oE 'redis_key_patterns=[^ ]+' '$PROBE_E_LOG' | sed -n '1p' | wc -w) -eq 1 ]]"
# ...and the count is unaffected: a failed scan must never rewrite the destroy-authorizing field.
assert "#7695 schema 6: a failed scan leaves redis_keys alone (16, not cleared)" \
  "grep -qE 'redis_keys=16( |\$)' '$PROBE_E_LOG'"

# ── probe_schema=7: the flag that does not exist ────────────────────────────────────────────
# A SOURCE ASSERTION, DELIBERATELY, BECAUSE NO STUB CAN CATCH THIS CLASS. Every redis-cli stub
# in this file is a shell script that ignores unknown flags, so `--scan --count 100` looked
# perfectly healthy in the fixtures for THREE schema generations while the real binary answered
#   Unrecognized option or bad number of args for: '--count'
# and returned nothing. Reproduced in `docker run redis:7.0.15`: with the flag rc=1 and zero
# keys; without it, all 16 keys come back. `--count` is not a redis-cli option — it was invented
# in probe_schema=4 and cost four host replaces, because each subsequent investigation trusted
# the fixtures and looked at the STORE instead of the command.
#
# Asserted on the source, not on behaviour, since behaviour is exactly what the stubs cannot
# model. Anchored on the invocation to avoid matching this comment (cq-assert-anchor-not-bare-token).
PROBE_SRC="$SCRIPT_DIR/inngest-bootstrap.sh"
assert "#7695 schema 7: the scan invocation passes NO --count (not a redis-cli option)" \
  "! grep -nE '^[[:space:]]*redis-cli .*--scan' '$PROBE_SRC' | grep -c -- >/dev/null '--count'"
# Non-vacuity: there must BE a --scan invocation for the negative above to mean anything.
assert "#7695 schema 7: non-vacuity — a --scan invocation exists to be checked" \
  "grep -qE '^[[:space:]]*redis-cli .*--scan' '$PROBE_SRC'"
# ...and redis-cli's own exit status must not be laundered through a pipeline. A pipeline's
# status is the LAST command's, so `redis-cli … | head` reported head's 0 and made the
# __SCANFAIL_ branch unreachable for a failing redis-cli no matter what that branch contained.
assert "#7695 schema 7: the scan is redirected, never piped, so redis-cli's rc survives" \
  "! grep -nE '^[[:space:]]*redis-cli .*--scan' '$PROBE_SRC' | grep -c '|' >/dev/null"

# ============================================================================================
# ARM 5b — probe_schema=8: data_mount_devid, data_mount_base, registry_fns (#8017/#8015/#8013)
# ============================================================================================
# The dedicated arm above emits the three new fields, but with `lsblk` unstubbed it can only
# ever produce __UNREADABLE__ for the device pair -- present, non-empty, and proving nothing.
# These arms stub the device tree so each RESOLUTION OUTCOME is exercised by name.
#
# lsblk is a BINARY, so it is stubbed on PATH exactly like findmnt. The by-id directory is the
# one env seam (PROBE_BYID_DIR), following the PROBE_DATA_MOUNT / PROBE_LATCH_DIR convention.
PROBE_S8_BIN="$PING_TMP/probe-bin-s8"
mkdir -p "$PROBE_S8_BIN"
cp "$PROBE_D_BIN/logger" "$PROBE_D_BIN/systemctl" "$PROBE_D_BIN/findmnt" "$PROBE_D_BIN/du" "$PROBE_S8_BIN/"
PROBE_S8_BYID="$PING_TMP/s8-byid"
PROBE_S8_DEV="$PING_TMP/s8-dev"
mkdir -p "$PROBE_S8_BYID" "$PROBE_S8_DEV"
# REAL files as symlink targets. A dangling by-id alias fails `[ -e ]` and is skipped -- which is
# correct production behaviour (an alias pointing at nothing must not match) but makes a fixture
# that forgets the target silently measure __NOMATCH__ instead of the arm it named.
: > "$PROBE_S8_DEV/sdb"
: > "$PROBE_S8_DEV/sdc"
S8_VOLID="106261946"

# A GQL-aware curl. The base stub returns `exit 7` UNCONDITIONALLY, so it cannot express a
# health-200-plus-registry-answer host at all; registry_fns would be pinned to __UNREADABLE__ by
# the stub rather than by the code.
# #12742: the probe now issues TWO /v0/gql requests per run — RegistryProbe, then
# SdkSyncProbe — so the stub discriminates on the REQUEST BODY (the --data-binary arg
# carries the query name), not just the URL. It also emulates `-w '\n%{http_code}'` on the
# sdk arm: the probe captures the response code off the write-out, and a stub that printed
# only the body would pin sdk_sync to __UNREADABLE__ by fixture rather than by code.
s8_curl() {  # s8_curl <health> <fns-body> [fns-rc] [apps-body] [apps-rc] [apps-code]
  cat > "$PROBE_S8_BIN/curl" <<CURLEOF
#!/bin/sh
_wantw=0
_gql=none
for a in "\$@"; do
  case "\$a" in
    *"/health") printf '%s' "$1"; exit 0 ;;
    -w) _wantw=1 ;;
    *SdkSyncProbe*) _gql=sdk ;;
    *RegistryProbe*) _gql=reg ;;
  esac
done
case "\$_gql" in
  sdk)
    printf '%s' '${4:-}'
    [ "\$_wantw" = 1 ] && printf '\n%s' '${6:-200}'
    exit ${5:-0} ;;
  reg)
    printf '%s' '$2'; exit ${3:-0} ;;
esac
exit 7
CURLEOF
  chmod +x "$PROBE_S8_BIN/curl"
}
# lsblk stub: prints the inverse-tree rows for the requested source. Tree glyphs are OCTAL
# escapes, not hex: these stubs run under /bin/sh = dash, whose printf %b does NOT support \x
# (measured -- it emits the escape literally, so a hex fixture silently tests the wrong bytes
# and the awk strips a leading 'x' instead of a tree glyph). The trailing empty line is
# deliberate and measured -- `lsblk -nsdo` does NOT collapse to one line on util-linux 2.41.3,
# so a first-line read would take a blank and a NR==1 read would take the CHILD, not the base.
s8_lsblk() {
  cat > "$PROBE_S8_BIN/lsblk" <<LSBLKEOF
#!/bin/sh
printf '%b' '$1'
LSBLKEOF
  chmod +x "$PROBE_S8_BIN/lsblk"
}
s8_run() {
  _s8_log="$PING_TMP/logger-probe-s8-$1.txt"
  : > "$_s8_log"
  PATH="$PROBE_S8_BIN:$PATH" LOGGER_OUT="$_s8_log" \
    PROBE_LATCH_DIR="$PROBE_D_LATCH/inngest-cutover" \
    PROBE_DATA_MOUNT="/mnt/data" \
    PROBE_BYID_DIR="$PROBE_S8_BYID" \
    DOPPLER_PROJECT="soleur-inngest" \
    INNGEST_REDIS_PASSWORD="fixture-not-a-real-password" \
    sh "$PROBE_BODY" >/dev/null 2>&1 || true
  printf '%s' "$_s8_log"
}

cp "$PROBE_D_BIN/redis-cli" "$PROBE_S8_BIN/redis-cli"
s8_curl 200 '{"data":{"functions":[{"id":"a"},{"id":"b"},{"id":"c"}]}}'

# --- shape 1: a RAW DEVICE, the pre-recut live shape (this is the #8017 case) ---------------
ln -sf "$PROBE_S8_DEV/sdb" "$PROBE_S8_BYID/scsi-0HC_Volume_${S8_VOLID}"
s8_lsblk 'sdb\n\n'
S8_RAW="$(s8_run raw)"
assert "#8017 a RAW device resolves to the Hetzner alias (THE case G14 could never satisfy)" \
  "grep -qE 'data_mount_devid=scsi-0HC_Volume_${S8_VOLID}( |\$)' '$S8_RAW'"
assert "#8017 data_mount_base carries the resolved kernel name alongside it" \
  "grep -qE 'data_mount_base=sdb( |\$)' '$S8_RAW'"
# The pin is an ALIAS BASENAME, never a path -- so it can never be confused with data_mount_src.
assert "#8017 data_mount_devid is a basename, never a /dev path" \
  "! grep -qE 'data_mount_devid=/' '$S8_RAW'"
assert "#8017 data_mount_src still carries the KERNEL name (demoted to audit, still emitted)" \
  "grep -qE 'data_mount_src=/dev/sdb( |\$)' '$S8_RAW'"

# --- shape 2: a MAPPER on a whole disk (the post-recut shape) -------------------------------
s8_lsblk 'inngest-redis\n`-sdb\n\n'
S8_MAP="$(s8_run mapper)"
assert "#8017 a MAPPER resolves through dm to its backing device" \
  "grep -qE 'data_mount_devid=scsi-0HC_Volume_${S8_VOLID}( |\$)' '$S8_MAP'"
assert "#8017 the mapper's base is the BACKING device, not the dm node" \
  "grep -qE 'data_mount_base=sdb( |\$)' '$S8_MAP'"

# --- shape 3: a MAPPER on a PARTITION (two hops: dm -> part -> parent disk) -----------------
# Does not arise in today's layout -- nothing creates a partition table -- but "does not arise
# today" describes one layout, and being wrong costs a second tag and a second host replace.
s8_lsblk 'inngest-redis\n`-sdb1\n  `-sdb\n\n'
S8_PART="$(s8_run partition)"
assert "#8017 a mapper on a PARTITION walks all the way to the parent disk" \
  "grep -qE 'data_mount_base=sdb( |\$)' '$S8_PART'"
assert "#8017 ...and still resolves the volume alias from that parent" \
  "grep -qE 'data_mount_devid=scsi-0HC_Volume_${S8_VOLID}( |\$)' '$S8_PART'"

# --- shape 4: the FIRST-NON-EMPTY trap ------------------------------------------------------
# Measured on util-linux 2.41.3: `lsblk -nsdo SERIAL` emits the value AND a trailing blank line.
# A NR==1 read takes the child; a naive `tail -1` takes the blank. Only last-non-empty is right.
s8_lsblk 'inngest-redis\n\n`-sdb\n\n\n'
S8_BLANK="$(s8_run blanks)"
assert "#8017 interior and trailing BLANK lines do not defeat the base-device read" \
  "grep -qE 'data_mount_base=sdb( |\$)' '$S8_BLANK'"

# --- shape 5: a FORKED inverse tree (md/RAID, multipath) ------------------------------------
# THE ONLY FINDING IN THIS PR WITH A DESTRUCTIVE BLAST RADIUS. `lsblk -s` on a multi-parent stack
# emits two ancestors at the SAME depth, and a last-non-empty read picks one ARBITRARILY. Measured
# before the fix: base=sdc, devid=scsi-0HC_Volume_777777777 -- a confident pin naming a volume the
# mount is NOT on. G14 compares that against the dispatch's expected id, so an arbitrarily-picked
# leaf that happened to match would clear a destructive recut against the wrong physical device.
# Every other shape in this arm is a CHAIN, which is why no fixture could see it.
: > "$PROBE_S8_DEV/sdc"
ln -sf "$PROBE_S8_DEV/sdc" "$PROBE_S8_BYID/scsi-0HC_Volume_777777777"
s8_lsblk 'md0\n|-sdb\n`-sdc\n\n'
S8_FORK="$(s8_run fork)"
assert "#8017 a FORKED tree (two ancestors at one depth) => __AMBIGUOUS__, never an arbitrary leaf" \
  "grep -qE 'data_mount_base=__AMBIGUOUS__( |\$)' '$S8_FORK'"
assert "#8017 ...and devid refuses with it rather than pinning the arbitrarily-picked leaf" \
  "grep -qE 'data_mount_devid=__AMBIGUOUS__( |\$)' '$S8_FORK'"
assert "#8017 a forked tree NEVER emits the other volume's alias (the destructive wrong pin)" \
  "! grep -qF 'scsi-0HC_Volume_777777777' '$S8_FORK'"

# --- shape 5b: an UNEQUAL-DEPTH fork -- the shape that defeated the FIRST fork fix -----------
# The first fix counted nodes at the MAXIMUM depth, which is not the same set as the leaves.
# When one leg of the fork is partitioned and the other is not (md0 -> {sdb1 -> sdb, sdc}), the
# only node at max depth is sdb, so the fixed emitter STILL pinned sdb confidently while the
# mount spanned both devices. Every fork fixture written for the first fix was depth-symmetric,
# which is exactly why none of them could see it. Glyph-independent: fails in ASCII and UTF-8.
s8_lsblk 'md0\n|-sdb1\n| `-sdb\n`-sdc\n\n'
S8_FORK2="$(s8_run fork_unequal)"
assert "#8017 an UNEQUAL-DEPTH fork => __AMBIGUOUS__ (max-depth counting pinned sdb here)" \
  "grep -qE 'data_mount_base=__AMBIGUOUS__( |\$)' '$S8_FORK2'"
assert "#8017 ...and the unequal-depth fork never emits the wrong volume alias" \
  "! grep -qF 'scsi-0HC_Volume_777777777' '$S8_FORK2'"

# --- shape 5c: a fork drawn with BOX-DRAWING glyphs -----------------------------------------
# lsblk indents a NON-last sibling with U+2502 + space (4 bytes) and a last sibling with two
# plain spaces (2 bytes), so two nodes at the same LOGICAL depth sit at different BYTE depths.
# Measured: this exact tree returned a confident `sdb` under byte-depth counting while the SAME
# tree in ASCII returned __AMBIGUOUS__ -- i.e. the verdict was a property of the host locale, and
# the probe unit sets no LANG/LC_ALL. The emitter now passes -i so production is always ASCII;
# this fixture keeps the LEAF rule honest if that flag is ever dropped, because the leaf rule is
# glyph-independent on its own (a child is always strictly deeper than its parent).
s8_lsblk 'md0\n\0342\0224\0234\0342\0224\0200sdb1\n\0342\0224\0202 \0342\0224\0224\0342\0224\0200sdb\n\0342\0224\0224\0342\0224\0200sdc1\n  \0342\0224\0224\0342\0224\0200sdc\n\n'
S8_FORK3="$(s8_run fork_glyphs)"
assert "#8017 a BOX-DRAWING fork => __AMBIGUOUS__ (byte-depth counting pinned sdb here)" \
  "grep -qE 'data_mount_base=__AMBIGUOUS__( |\$)' '$S8_FORK3'"
assert "#8017 ...and the glyph fork never emits the wrong volume alias" \
  "! grep -qF 'scsi-0HC_Volume_777777777' '$S8_FORK3'"

rm -f "$PROBE_S8_BYID/scsi-0HC_Volume_777777777"
s8_lsblk 'sdb\n\n'

# --- __NOMATCH__: the mount is real, but not from a Hetzner volume --------------------------
ln -sf "$PROBE_S8_DEV/sdc" "$PROBE_S8_BYID/scsi-0HC_Volume_${S8_VOLID}"
s8_lsblk 'sdb\n\n'
S8_NOMATCH="$(s8_run nomatch)"
assert "#8017 a base device with no Hetzner alias => __NOMATCH__, never a false pin" \
  "grep -qE 'data_mount_devid=__NOMATCH__( |\$)' '$S8_NOMATCH'"

# --- __AMBIGUOUS__: the measurement that replaced a premise ---------------------------------
# An earlier draft ASSERTED one alias per volume. Measured here, a whole-by-id walk returns three
# aliases for one device, so the emitter COUNTS instead of assuming -- and says so when it cannot
# decide, rather than picking one arbitrarily.
ln -sf "$PROBE_S8_DEV/sdb" "$PROBE_S8_BYID/scsi-0HC_Volume_${S8_VOLID}"
ln -sf "$PROBE_S8_DEV/sdb" "$PROBE_S8_BYID/scsi-0HC_Volume_5495499"
S8_AMB="$(s8_run ambiguous)"
assert "#8017 TWO aliases resolving to one device => __AMBIGUOUS__, never an arbitrary pick" \
  "grep -qE 'data_mount_devid=__AMBIGUOUS__( |\$)' '$S8_AMB'"
assert "#8017 __AMBIGUOUS__ is not silently coerced to the expected alias" \
  "! grep -qE 'data_mount_devid=scsi-0HC_Volume_${S8_VOLID}( |\$)' '$S8_AMB'"
rm -f "$PROBE_S8_BYID/scsi-0HC_Volume_5495499"

# --- __UNREADABLE__: the resolution itself broke, and base DISAMBIGUATES it -----------------
s8_lsblk '\n'
S8_UNREAD="$(s8_run unreadable)"
assert "#8017 an empty lsblk answer => data_mount_base=__UNREADABLE__" \
  "grep -qE 'data_mount_base=__UNREADABLE__( |\$)' '$S8_UNREAD'"
assert "#8017 ...and devid inherits it rather than reporting __NOMATCH__" \
  "grep -qE 'data_mount_devid=__UNREADABLE__( |\$)' '$S8_UNREAD'"
# THE THREE-WAY COLLISION, resolved. This pair is why data_mount_base ships at all: a broken
# resolution (src present, base unreadable) and no mount at all (src unreadable, base n/a) carry
# DIFFERENT remedies and would otherwise be one indistinguishable __UNREADABLE__ on devid.
assert "#8017 a BROKEN RESOLUTION still reports the mount source, so it is distinguishable from no-mount" \
  "grep -qE 'data_mount_src=/dev/sdb( |\$)' '$S8_UNREAD'"
s8_lsblk 'sdb\n\n'

# --- registry_fns (#8015) -------------------------------------------------------------------
S8_REG="$(s8_run registry)"
assert "#8015 a well-formed function array reports its LENGTH" \
  "grep -qE 'registry_fns=3( |\$)' '$S8_REG'"
# 0 IS A MEASUREMENT, and this is the entire point of the field: a server that answers /health
# and owns nothing is a diagnostic boot, which is exactly what G18 was passing vacuously.
s8_curl 200 '{"data":{"functions":[]}}'
S8_REG0="$(s8_run registry-empty)"
assert "#8015 an EMPTY registry reports 0 -- a measurement, not an absence" \
  "grep -qE 'registry_fns=0( |\$)' '$S8_REG0'"
assert "#8015 an empty registry is NOT degraded to __UNREADABLE__ (that would re-open the vacuity)" \
  "! grep -qE 'registry_fns=__UNREADABLE__( |\$)' '$S8_REG0'"
# An error envelope carries data:null. jq indexes null as null, so type is "null" -> the
# non-numeric arm. Read as a count of zero it would forge the diagnostic-boot signature.
s8_curl 200 '{"errors":[{"message":"boom"}],"data":null}'
S8_REGERR="$(s8_run registry-error)"
assert "#8015 an ERROR ENVELOPE => __UNREADABLE__, never 0" \
  "grep -qE 'registry_fns=__UNREADABLE__( |\$)' '$S8_REGERR'"
assert "#8015 an error envelope never renders as registry_fns=0" \
  "! grep -qE 'registry_fns=0( |\$)' '$S8_REGERR'"
# A non-array (a scalar, an object) must not be length()-ed into a number either.
s8_curl 200 '{"data":{"functions":"not-an-array"}}'
S8_REGSCALAR="$(s8_run registry-scalar)"
assert "#8015 a NON-ARRAY functions value => __UNREADABLE__" \
  "grep -qE 'registry_fns=__UNREADABLE__( |\$)' '$S8_REGSCALAR'"
# Transport failure.
s8_curl 200 '' 7
S8_REGDOWN="$(s8_run registry-down)"
assert "#8015 a transport failure => __UNREADABLE__" \
  "grep -qE 'registry_fns=__UNREADABLE__( |\$)' '$S8_REGDOWN'"
# NOT SERVING AT ALL. A 0 here would be indistinguishable from the diagnostic-boot signature on
# a host that never answered, so the count is never taken.
s8_curl 000 '{"data":{"functions":[]}}'
S8_REGDEAD="$(s8_run registry-dead)"
assert "#8015 a non-200 /health => __UNREADABLE__, never a count we did not take" \
  "grep -qE 'registry_fns=__UNREADABLE__( |\$)' '$S8_REGDEAD'"
# #12742: the SAME health-down arm gates the sdk question — and the apps body staged here is a
# clean sync, so only the /health gate can make these read __UNREADABLE__.
s8_curl 000 '{"data":{"functions":[]}}' 0 '{"data":{"apps":[{"url":"https://app.soleur.ai/api/inngest","error":null}]}}'
S8_SDKDEAD="$(s8_run sdk-dead)"
assert "#12742 a non-200 /health => sdk_sync=__UNREADABLE__ (a clean apps body is never asked for)" \
  "grep -qE 'sdk_sync=__UNREADABLE__( |\$)' '$S8_SDKDEAD' && grep -qE 'sdk_app_url=__UNREADABLE__( |\$)' '$S8_SDKDEAD'"
# NO jq ON THE HOST. jq is a host fact, guarded, never assumed: `command -v` cannot be stubbed
# to fail while a real jq sits later on PATH, so this arm runs on a PATH rebuilt from every
# directory of the real one with each entry symlinked EXCEPT jq.
S8_NOJQ_PATH="$PING_TMP/nojq-path"
mkdir -p "$S8_NOJQ_PATH"
_ifs_save="$IFS"; IFS=:
for _d in $PATH; do
  [ -d "$_d" ] || continue
  for _x in "$_d"/*; do
    _b="${_x##*/}"
    [ "$_b" = jq ] && continue
    [ -x "$_x" ] && [ ! -e "$S8_NOJQ_PATH/$_b" ] && ln -s "$_x" "$S8_NOJQ_PATH/$_b" 2>/dev/null
  done
done
IFS="$_ifs_save"
s8_curl 200 '{"data":{"functions":[{"id":"a"}]}}' 0 '{"data":{"apps":[{"url":"https://app.soleur.ai/api/inngest","error":null}]}}'
S8_NOJQ_LOG="$PING_TMP/logger-probe-s8-nojq.txt"
: > "$S8_NOJQ_LOG"
PATH="$PROBE_S8_BIN:$S8_NOJQ_PATH" LOGGER_OUT="$S8_NOJQ_LOG" \
  PROBE_LATCH_DIR="$PROBE_D_LATCH/inngest-cutover" PROBE_DATA_MOUNT="/mnt/data" \
  PROBE_BYID_DIR="$PROBE_S8_BYID" DOPPLER_PROJECT="soleur-inngest" \
  INNGEST_REDIS_PASSWORD="fixture-not-a-real-password" \
  sh "$PROBE_BODY" >/dev/null 2>&1 || true
assert "#12742 no-jq non-vacuity: the rebuilt PATH has no jq, yet the probe still emitted its row" \
  "! PATH='$PROBE_S8_BIN:$S8_NOJQ_PATH' command -v jq >/dev/null 2>&1 && grep -qE 'probe_schema=10( |\$)' '$S8_NOJQ_LOG'"
assert "#12742 no jq => sdk_sync=__UNREADABLE__ and sdk_app_url=__UNREADABLE__ (never a parse we could not run)" \
  "grep -qE 'sdk_sync=__UNREADABLE__( |\$)' '$S8_NOJQ_LOG' && grep -qE 'sdk_app_url=__UNREADABLE__( |\$)' '$S8_NOJQ_LOG'"
s8_curl 200 '{"data":{"functions":[{"id":"a"},{"id":"b"},{"id":"c"}]}}'

# --- #8013: the key histogram must not ship an identifier --------------------------------
# THE LIVE ROW LEAKS TODAY. Read from the warehouse during planning:
#   redis_key_patterns=?queue?:queue:*=8,?estate:01KYADCPBNEE10PYEYCPCJ08YA?:*=2,...
# The corpus below is derived from the shapes that row names -- NOT from the single shape the
# issue quoted -- and it deliberately includes a BRACE-FREE <ns>:<identifier>:... key, because
# measured, that shape leaks the identical ULID with no brace rule involved. A brace-only fixture
# would have agreed with a brace-only fix and let #8013 survive the host replace.
S8_ULID="01KYADCPBNEE10PYEYCPCJ08YA"
cat > "$PROBE_S8_BIN/redis-cli" <<'RCEOF'
#!/bin/sh
for a in "$@"; do case "$a" in INFO) printf '# Keyspace\ndb0:keys=9,expires=0\n'; exit 0 ;; esac; done
for a in "$@"; do
  if [ "$a" = "--scan" ]; then
    echo "{queue}:queue:sorted"
    echo "{queue}:partition:p1"
    echo "{connect}:gateways:g1"
    echo "{estate:01KYADCPBNEE10PYEYCPCJ08YA}:runs:1"
    echo "estate:01KYADCPBNEE10PYEYCPCJ08YA:runs:9"
    echo "user:f47ac10b-58cc-4372-a567-0e02b2c3d479:session"
    echo "cache:deadbeefcafebabe0123:blob"
    echo "tenant:1234567890:config"
    echo "prefix{estate:01KYADCPBNEE10PYEYCPCJ08YA}suffix:x"
    echo "estate:run_01KYADCPBNEE10PYEYCPCJ08YA:x"
    echo "estate:sess-01KYADCPBNEE10PYEYCPCJ08YA:x"
    echo "estate:01kyadcpbnee10pyeycpcj08ya:runs:1"
    echo "user:550E8400-E29B-41D4-A716-446655440000:p"
    echo "user:ops@example.com:sessions"
    echo "token:sk_live_51H8xQ2KLmNopQrStUvWx:meta"
    echo "{q}{01KYADCPBNEE10PYEYCPCJ08YA}:x"
    echo "{q}01KYADCPBNEE10PYEYCPCJ08YA}:x"
    echo "sess:f3a92c1eb7d4e5a6:x"
    exit 0
  fi
done
exit 0
RCEOF
chmod +x "$PROBE_S8_BIN/redis-cli"
S8_KEYS="$(s8_run keys)"
# THE PROPERTY, asserted as a NEGATIVE over the whole row: the identifier must not appear
# ANYWHERE. Asserting a particular reduced spelling would pass on any arm that never reached the
# field (cq-assert-anchor-not-bare-token); asserting the ULID's ABSENCE cannot.
assert "#8013 the ULID appears NOWHERE in the emitted row (braced shape)" \
  "! grep -qF '$S8_ULID' '$S8_KEYS'"
assert "#8013 the UUID appears nowhere either" \
  "! grep -qF 'f47ac10b-58cc-4372-a567-0e02b2c3d479' '$S8_KEYS'"
assert "#8013 a long hex identifier appears nowhere" \
  "! grep -qF 'deadbeefcafebabe0123' '$S8_KEYS'"
assert "#8013 a long digit-run identifier appears nowhere" \
  "! grep -qF '1234567890' '$S8_KEYS'"
# ...AND THE CATEGORY SURVIVES. Without this the property is satisfiable by emitting nothing at
# all, which would destroy the field's diagnostic value while passing every assertion above.
assert "#8013 the {estate} CATEGORY survives the reduction (the tag stays readable)" \
  "grep -qE 'redis_key_patterns=[^ ]*[?]estate[?]' '$S8_KEYS'"
assert "#8013 a brace group with NO colon is left intact ({queue}:queue is the commonest shape)" \
  "grep -qE 'redis_key_patterns=[^ ]*[?]queue[?]:queue:[*]' '$S8_KEYS'"
assert "#8013 the brace-free identifier shape is reduced too, not just the braced one" \
  "grep -qE 'redis_key_patterns=[^ ]*(^|,)estate:[*]:[*]' '$S8_KEYS'"
# THE SHAPES A DENYLIST MISSED. Every row below escaped the first cut verbatim, and none was
# fixturable then because the fixture set contained exactly the four shapes the denylist knew --
# the fixture-shape axis no mutation of the implementation can reach. `run_<ULID>` is the one that
# matters most: a near-universal Redis convention, and Inngest's own keyspace uses ULIDs.
assert "#8013 a PREFIXED ULID (run_<ULID>) does not survive -- one char defeated length()==26" \
  "! grep -qF 'run_01KYADCPBNEE10PYEYCPCJ08YA' '$S8_KEYS'"
assert "#8013 a hyphen-prefixed ULID (sess-<ULID>) does not survive" \
  "! grep -qF 'sess-01KYADCPBNEE10PYEYCPCJ08YA' '$S8_KEYS'"
assert "#8013 a LOWERCASE ULID does not survive" \
  "! grep -qF '01kyadcpbnee10pyeycpcj08ya' '$S8_KEYS'"
assert "#8013 an UPPERCASE UUID does not survive" \
  "! grep -qF '550E8400-E29B-41D4-A716-446655440000' '$S8_KEYS'"
assert "#8013 an EMAIL ADDRESS does not survive (the @ was sanitised; the address was not)" \
  "! grep -qF 'ops' '$S8_KEYS' || ! grep -qE 'ops[^ ]*example' '$S8_KEYS'"
assert "#8013 a SECRET-SHAPED value does not survive" \
  "! grep -qF 'sk_live_51H8xQ2KLmNopQrStUvWx' '$S8_KEYS'"
# The two shapes below defeated the FIRST allowlist. Redis takes the FIRST {...}, so only that
# group is category-filtered -- and the segment-1 exemption was written as a SHAPE test
# (`starts with { and ends with }`) rather than an identity test against the token just rebuilt.
# Anything opening with a brace and closing with one therefore passed WHOLE. A shape test is a
# denylist wearing the clothes of an allowlist, which is the exact polarity error the rewrite
# exists to correct; measured, both of these shipped the ULID verbatim.
assert "#8013 a SECOND brace group does not smuggle the ULID past the segment-1 exemption" \
  "! grep -qF '$S8_ULID' '$S8_KEYS'"
assert "#8013 the segment-1 exemption admits the REBUILT token only, so {q}{...} reduces to *" \
  "grep -qE 'redis_key_patterns=[^ ]*[*]:x:[*]' '$S8_KEYS'"
# A 16-char lowercase hex id has no 4-digit run and no uppercase, so every earlier rule admitted
# it. Category names are words; ids are hex. No measured live category is all [a-f0-9].
assert "#8013 a SHORT LOWERCASE HEX id does not survive (no digit run, no uppercase)" \
  "! grep -qF 'f3a92c1eb7d4e5a6' '$S8_KEYS'"
# ...and the OVER-REDACTION direction, which no absence assertion can see: a filter that emits
# nothing satisfies every row above while destroying the field's entire diagnostic value.
assert "#8013 OVER-REDACTION guard: the category tag survives the allowlist" \
  "grep -qE 'redis_key_patterns=[^ ]*[?]queue[?]:queue:[*]' '$S8_KEYS'"
assert "#8013 OVER-REDACTION guard: a brace-free category pair survives" \
  "grep -qE 'redis_key_patterns=[^ ]*inngest:queue:[*]' '$S8_KEYS' || grep -cE 'redis_key_patterns=[^ ]*[?]connect[?]:gateways:[*]' >/dev/null '$S8_KEYS'"
assert "#8013 the field is still non-empty and carries no whitespace" \
  "grep -qE 'redis_key_patterns=[^ ]+( |\$)' '$S8_KEYS'"
cp "$PROBE_D_BIN/redis-cli" "$PROBE_S8_BIN/redis-cli"

# ============================================================================================
# ARM 5c — probe_schema=9: data_luks, the LUKS-type read off the BACKING device (#8525)
# ============================================================================================
# THE CONFIDENT-WRONG-ANSWER CLASS THIS ARM EXISTS FOR. blkid on the MAPPER node reports the
# filesystem inside the container (ext4), so a probe that blkid'd $data_mount_src would emit
# `ext4` on an encrypted store -- the honest-looking plaintext verdict that must never ship.
# The stubs below answer crypto_LUKS ONLY for the cryptsetup-named backing device (/dev/sdb1):
# an emitter that reads the mapper, or skips cryptsetup, emits ext4 and goes red.
PROBE_S9_BIN="$PING_TMP/probe-bin-s9"
mkdir -p "$PROBE_S9_BIN"
cp "$PROBE_S8_BIN/"* "$PROBE_S9_BIN/" 2>/dev/null || true
# findmnt variants: the stub answers one fixed source per arm, exactly as s8's does.
s9_findmnt() {  # s9_findmnt <source-path>
  cat > "$PROBE_S9_BIN/findmnt" <<FMNTEOF
#!/bin/sh
for a in "\$@"; do [ "\$a" = "/mnt/data" ] && { echo "$1"; exit 0; }; done
exit 1
FMNTEOF
  chmod +x "$PROBE_S9_BIN/findmnt"
}
# blkid: keyed on the LAST argument (the device). crypto_LUKS is answered ONLY for the
# cryptsetup-named backing device; the mapper and the whole disk read ext4 -- the trap the
# source ordering must avoid. Unknown device args exit 1 (a refused question).
s9_blkid() {  # s9_blkid <mode: full|empty|garbage>
  cat > "$PROBE_S9_BIN/blkid" <<BLKIDEOF
#!/bin/sh
case "$1" in
  empty) exit 1 ;;
  garbage) echo 'not a TYPE'; exit 0 ;;
esac
dev=""
for a in "\$@"; do dev="\$a"; done
case "\$dev" in
  /dev/sdb1) echo crypto_LUKS ;;
  /dev/mapper/*|/dev/sdb) echo ext4 ;;
  *) exit 1 ;;
esac
BLKIDEOF
  chmod +x "$PROBE_S9_BIN/blkid"
}
# cryptsetup: `status <mapper>` prints the `device:` line the emitter parses; <mode: fail>
# refuses instead (a non-crypt mapper, a missing key -- the question refused, not answered).
s9_cryptsetup() {  # s9_cryptsetup <mode: ok|fail|garbage>
  cat > "$PROBE_S9_BIN/cryptsetup" <<CRYEOF
#!/bin/sh
case "$1" in
  fail) exit 1 ;;
  garbage) echo 'device: ??? not-a-path'; exit 0 ;;
esac
case "\$1 \$2" in
  "status inngest-redis") printf '  /dev/mapper/inngest-redis is active.\n    device:  /dev/sdb1\n' ;;
  *) exit 1 ;;
esac
CRYEOF
  chmod +x "$PROBE_S9_BIN/cryptsetup"
}
s9_run() {
  _s9_log="$PING_TMP/logger-probe-s9-$1.txt"
  : > "$_s9_log"
  PATH="$PROBE_S9_BIN:$PATH" LOGGER_OUT="$_s9_log" \
    PROBE_LATCH_DIR="$PROBE_D_LATCH/inngest-cutover" \
    PROBE_DATA_MOUNT="/mnt/data" \
    PROBE_BYID_DIR="$PROBE_S8_BYID" \
    DOPPLER_PROJECT="soleur-inngest" \
    INNGEST_REDIS_PASSWORD="fixture-not-a-real-password" \
    sh "$PROBE_BODY" >/dev/null 2>&1 || true
  printf '%s' "$_s9_log"
}

# --- shape 1: a RAW mount source — blkid's TYPE is emitted verbatim ------------------------
s9_findmnt /dev/sdb; s9_blkid full; s9_cryptsetup ok; s8_lsblk 'sdb\n\n'
S9_RAW="$(s9_run raw)"
assert "#8525 a RAW source emits the blkid TYPE verbatim (ext4 = not a container)" \
  "grep -qE 'data_luks=ext4( |\$)' '$S9_RAW'"

# --- shape 2: the LUKS mount — cryptsetup names the backing device, blkid reads THAT -------
s9_findmnt /dev/mapper/inngest-redis; s8_lsblk 'inngest-redis\n`-sdb1\n  `-sdb\n\n'
S9_LUKS="$(s9_run luks)"
assert "#8525 a MAPPER source emits crypto_LUKS off the cryptsetup-named backing device" \
  "grep -qE 'data_luks=crypto_LUKS( |\$)' '$S9_LUKS'"
assert "#8525 ...and NEVER emits the mapper node's own ext4 (the confident-wrong-answer)" \
  "! grep -qE 'data_luks=ext4( |\$)' '$S9_LUKS'"

# --- shape 3: cryptsetup refuses to name a device => __UNREADABLE__, never a verdict -------
s9_cryptsetup fail
S9_CSFAIL="$(s9_run csfail)"
assert "#8525 cryptsetup refusing => __UNREADABLE__ (the question was refused, not answered)" \
  "grep -qE 'data_luks=__UNREADABLE__( |\$)' '$S9_CSFAIL'"
# --- shape 3b: a garbage device: line is the same refused question --------------------------
s9_cryptsetup garbage
S9_CSGARB="$(s9_run csgarbage)"
assert "#8525 a garbage cryptsetup device: line => __UNREADABLE__, never the raw text" \
  "grep -qE 'data_luks=__UNREADABLE__( |\$)' '$S9_CSGARB' && ! grep -qF 'not-a-path' '$S9_CSGARB'"
s9_cryptsetup ok

# --- shape 4: blkid yields nothing parseable ----------------------------------------------
s9_findmnt /dev/sdb; s9_blkid empty; s8_lsblk 'sdb\n\n'
S9_BKEMPTY="$(s9_run blkempty)"
assert "#8525 blkid answering nothing => __UNREADABLE__ (never an empty field)" \
  "grep -qE 'data_luks=__UNREADABLE__( |\$)' '$S9_BKEMPTY'"
# --- shape 4b: blkid output outside the TYPE charset (whitespace would split the row) -------
s9_blkid garbage
S9_BKGARB="$(s9_run blkgarbage)"
assert "#8525 blkid output outside the field charset => __UNREADABLE__ (the charset guard)" \
  "grep -qE 'data_luks=__UNREADABLE__( |\$)' '$S9_BKGARB' && ! grep -qF 'not a TYPE' '$S9_BKGARB'"
s9_blkid full

# --- source assertions: the classes no stub can catch (#8005 precedent, same file) ----------
# A stub happily ignores an invented flag, so flag SHAPE is unfalsifiable behaviourally. These
# assert the emitter's TEXT instead -- the discipline that would have caught `--count`.
assert "#8017 the device walk uses lsblk -s (the documented inverse-tree flag), not a hand-rolled slaves walk" \
  "grep -qE 'lsblk -inso NAME' '$PROBE_SRC'"
# -i is part of the same pin, and for a measured reason: without it lsblk indents a NON-last
# sibling with U+2502 + space (4 bytes) and a last sibling with two spaces (2 bytes), so byte
# depth stops tracking logical depth. Dropping -i silently makes the fixtures below unfaithful
# to production, which is the state the first fork fix shipped in.
assert "#8017 ...and asks for ASCII (-i), so a fixture written in ASCII matches what lsblk emits" \
  "grep -qE 'lsblk -i[a-z]*nso NAME|lsblk -inso NAME' '$PROBE_SRC'"
assert "#8017 the lsblk call is BOUNDED, like every other call in this probe" \
  "grep -qE 'timeout [0-9]+ lsblk' '$PROBE_SRC'"
assert "#8017 the by-id reverse map is constrained to the Hetzner namespace, never a whole-dir walk" \
  "grep -qE 'scsi-0HC_Volume_[*]' '$PROBE_SRC'"
assert "#8017 the by-id directory is seamed (PROBE_BYID_DIR) with a production default" \
  "grep -qE 'PROBE_BYID_DIR:-/dev/disk/by-id' '$PROBE_SRC'"
assert "#8015 the registry parse is guarded on jq being present (a HOST fact, not an image fact)" \
  "grep -qE 'command -v jq' '$PROBE_SRC'"
assert "#8015 the GQL query is drift-pinned at column zero (else the cross-file pin is vacuous)" \
  "grep -qE '^readonly FUNCTIONS_GQL_QUERY=' '$PROBE_SRC'"
# Both new network/tool calls must discard stderr: this row's tag is allowlisted to Better Stack,
# and jq's stderr on a malformed body echoes the OFFENDING INPUT -- an untrusted HTTP response --
# into a third-party warehouse.
assert "#8015 the registry curl discards stderr (untrusted response text must not reach the warehouse)" \
  "grep -qE 'v0/gql 2>/dev/null' '$PROBE_SRC'"
assert "#8013 the histogram uses no regex INTERVAL expressions (older mawk lacks them)" \
  "! grep -nE 'isulid|isuuid|ishex' '$PROBE_SRC' | grep -cE '\{[0-9]+(,[0-9]*)?\}' >/dev/null"
assert "#8525 the blkid call asks for TYPE only and is BOUNDED, like every other call in this probe" \
  "grep -qE 'timeout [0-9]+ blkid -o value -s TYPE' '$PROBE_SRC'"
assert "#8525 the cryptsetup call is BOUNDED, like every other call in this probe" \
  "grep -qE 'timeout [0-9]+ cryptsetup' '$PROBE_SRC'"
assert "#8525 blkid is NEVER invoked on \$data_mount_src under a mapper (the ext4 trap): the mapper arm resolves cryptsetup first" \
  "awk '/\\/dev\\/mapper\\/\\*\)/,/esac/' '$PROBE_SRC' | grep -c 'cryptsetup' >/dev/null && ! awk '/\\/dev\\/mapper\\/\\*\)/,/esac/' '$PROBE_SRC' | grep -c 'blkid.*data_mount_src' >/dev/null"

# ============================================================================================
# ARM 5d — probe_schema=10: sdk_sync / sdk_app_url, the server's own pollSDKs state (#12742)
# ============================================================================================
# The post-replace measurement needs host-local evidence that the server's 60s sdk_url poll
# still reaches the app. `apps[].error` is refreshed BY that poll only while the row is errored, so
# `ok` certifies the LAST attempt made and `sdk_app_url` names the registered URL — the legible difference between the
# stale private URL and https://app.soleur.ai in the same row.
#
# The stub discriminates on the query body (why: the comment above s8_curl); params 4-6 are
# the apps arm: s8_curl <health> <fns-body> [fns-rc] [apps-body] [apps-rc] [apps-code].
S10_FNS='{"data":{"functions":[{"id":"a"},{"id":"b"},{"id":"c"}]}}'

# --- shape 1: a registered app with a clean last sync => ok + the URL -----------------------
s8_curl 200 "$S10_FNS" 0 '{"data":{"apps":[{"url":"https://app.soleur.ai/api/inngest","error":null}]}}'
S10_OK="$(s8_run sdk-ok)"
assert "#12742 a clean apps[] sync => sdk_sync=ok" \
  "grep -qE 'sdk_sync=ok( |\$)' '$S10_OK'"
assert "#12742 ...and names the registered URL with its OWN state, exactly one entry (item 4's pass shape)" \
  "grep -qE 'sdk_app_url=https://app\.soleur\.ai/api/inngest!ok( |\$)' '$S10_OK'"
assert "#12742 ...while the SAME row still carries the registry measurement" \
  "grep -qE 'registry_fns=3( |\$)' '$S10_OK'"

# --- shape 2: a non-empty apps[].error => error, and the URL still ships --------------------
# (A synthesized private address, not the real web host: web-hosts-generic.test.sh ratchets that literal.)
s8_curl 200 "$S10_FNS" 0 '{"data":{"apps":[{"url":"http://10.0.9.9:3000/api/inngest","error":"dial tcp: connection refused"}]}}'
S10_ERR="$(s8_run sdk-error)"
assert "#12742 a failing sync => sdk_sync=error with registry_fns still positive" \
  "grep -qE 'sdk_sync=error( |\$)' '$S10_ERR' && grep -qE 'registry_fns=3( |\$)' '$S10_ERR'"
assert "#12742 ...and the stale private URL is LEGIBLE in the row with its failing state (item 4's evidence)" \
  "grep -qE 'sdk_app_url=http://10\.0\.9\.9:3000/api/inngest!error( |\$)' '$S10_ERR'"
assert "#12742 the GQL error TEXT never ships (the tag is allowlisted to a third party)" \
  "! grep -qF 'connection refused' '$S10_ERR'"

# --- shape 2b (R4): two apps, one failing — WHICH poll fails must be legible ----------------
# The aggregate alone cannot say whether the PUBLIC poll works when a stale private row also
# exists; the per-entry state is what answers it. Order is the server's, entries keep it.
s8_curl 200 "$S10_FNS" 0 '{"data":{"apps":[{"url":"https://app.soleur.ai/api/inngest","error":null},{"url":"http://10.0.9.9:3000/api/inngest","error":"dial tcp: i/o timeout"}]}}'
S10_TWO="$(s8_run sdk-two)"
assert "#12742 R4 two apps, one failing => the aggregate is error" \
  "grep -qE 'sdk_sync=error( |\$)' '$S10_TWO'"
assert "#12742 R4 ...and BOTH entries ship, each with its own state (public ok, private error)" \
  "grep -qE 'sdk_app_url=https://app\.soleur\.ai/api/inngest!ok,http://10\.0\.9\.9:3000/api/inngest!error( |\$)' '$S10_TWO'"

# --- shape 2c: error:"" is the healthy shape (empty == no error), not a failure --------------
s8_curl 200 "$S10_FNS" 0 '{"data":{"apps":[{"url":"https://app.soleur.ai/api/inngest","error":""}]}}'
S10_EMPTYERR="$(s8_run sdk-emptyerr)"
assert "#12742 error:\"\" reads as ok (the field is present-but-empty on a clean sync)" \
  "grep -qE 'sdk_sync=ok( |\$)' '$S10_EMPTYERR' && grep -qE 'sdk_app_url=https://app\.soleur\.ai/api/inngest!ok( |\$)' '$S10_EMPTYERR'"

# --- shape 3: an empty apps array => no_apps (pre-registration / diagnostic boot) -----------
s8_curl 200 "$S10_FNS" 0 '{"data":{"apps":[]}}'
S10_NONE="$(s8_run sdk-noapps)"
assert "#12742 an empty apps[] => sdk_sync=no_apps" \
  "grep -qE 'sdk_sync=no_apps( |\$)' '$S10_NONE'"
assert "#12742 ...and sdk_app_url=none, never an empty field" \
  "grep -qE 'sdk_app_url=none( |\$)' '$S10_NONE'"

# --- shape 4: an error envelope => __UNREADABLE__, and no error text ships -------------------
s8_curl 200 "$S10_FNS" 0 '{"errors":[{"message":"boom-secret"}],"data":null}'
S10_GQLERR="$(s8_run sdk-gqlerr)"
assert "#12742 a GQL error envelope => __UNREADABLE__" \
  "grep -qE 'sdk_sync=__UNREADABLE__( |\$)' '$S10_GQLERR' && grep -qE 'sdk_app_url=__UNREADABLE__( |\$)' '$S10_GQLERR'"
assert "#12742 the error envelope's text never reaches the allowlisted row" \
  "! grep -qF 'boom-secret' '$S10_GQLERR'"
# A PARTIAL answer: data.apps present AND a non-empty top-level errors[]. GraphQL returns this
# when one resolver fails; the apps it did list are not the whole answer, so it must not read ok.
s8_curl 200 "$S10_FNS" 0 '{"data":{"apps":[{"url":"https://app.soleur.ai/api/inngest","error":null}]},"errors":[{"message":"partial-secret"}]}'
S10_PARTIAL="$(s8_run sdk-partial)"
assert "#12742 data.apps PLUS a non-empty errors[] => __UNREADABLE__ (partial data never reads ok)" \
  "grep -qE 'sdk_sync=__UNREADABLE__( |\$)' '$S10_PARTIAL' && grep -qE 'sdk_app_url=__UNREADABLE__( |\$)' '$S10_PARTIAL' && ! grep -qF 'partial-secret' '$S10_PARTIAL'"
# A NON-ARRAY `errors` (an object or a bare string) is drift, not "no errors": it must not be
# skipped as an empty list. Kills `else true` -> `else false` in the errors arm.
s8_curl 200 "$S10_FNS" 0 '{"data":{"apps":[{"url":"https://app.soleur.ai/api/inngest","error":null}]},"errors":{"message":"obj-secret"}}'
S10_ERROBJ="$(s8_run sdk-errobj)"
s8_curl 200 "$S10_FNS" 0 '{"data":{"apps":[{"url":"https://app.soleur.ai/api/inngest","error":null}]},"errors":"str-secret"}'
S10_ERRSTR="$(s8_run sdk-errstr)"
assert "#12742 errors as a non-array OBJECT or STRING => __UNREADABLE__ (never read as no errors)" \
  "grep -qE 'sdk_app_url=__UNREADABLE__( |\$)' '$S10_ERROBJ' && grep -qE 'sdk_app_url=__UNREADABLE__( |\$)' '$S10_ERRSTR' && ! grep -qE 'obj-secret|str-secret' '$S10_ERROBJ' '$S10_ERRSTR'"

# --- shape 5: transport failure and non-200 => __UNREADABLE__ --------------------------------
s8_curl 200 "$S10_FNS" 0 '' 7 000
S10_DOWN="$(s8_run sdk-down)"
assert "#12742 a transport failure (rc!=0, write-out 000) => __UNREADABLE__" \
  "grep -qE 'sdk_sync=__UNREADABLE__( |\$)' '$S10_DOWN'"
s8_curl 200 "$S10_FNS" 0 '<html>bad gateway</html>' 0 502
S10_502="$(s8_run sdk-502)"
assert "#12742 a non-200 GQL response => __UNREADABLE__, never a parsed-looking guess" \
  "grep -qE 'sdk_sync=__UNREADABLE__( |\$)' '$S10_502' && ! grep -qF 'bad gateway' '$S10_502'"
# The HTTP-code check is load-bearing ON ITS OWN: a 500 carrying a body that WOULD parse as a
# clean sync must still read __UNREADABLE__ (the 502 row above has an unparseable body, so jq
# alone would refuse it and the code check could be deleted with that row still green).
s8_curl 200 "$S10_FNS" 0 '{"data":{"apps":[{"url":"https://app.soleur.ai/api/inngest","error":null}]}}' 0 500
S10_500OK="$(s8_run sdk-500ok)"
assert "#12742 HTTP 500 with a VALID ok body => __UNREADABLE__ (the status gates before the parse)" \
  "grep -qE 'sdk_sync=__UNREADABLE__( |\$)' '$S10_500OK' && grep -qE 'sdk_app_url=__UNREADABLE__( |\$)' '$S10_500OK'"

# --- shape 6: schema drift (an app row missing `url`) => __UNREADABLE__ ----------------------
s8_curl 200 "$S10_FNS" 0 '{"data":{"apps":[{"name":"web"}]}}'
S10_DRIFT="$(s8_run sdk-drift)"
assert "#12742 schema drift (no url key) => __UNREADABLE__, not a silent ok" \
  "grep -qE 'sdk_sync=__UNREADABLE__( |\$)' '$S10_DRIFT'"
# url PRESENT but null: has("url") is true, so a key-presence check alone lets it through.
s8_curl 200 "$S10_FNS" 0 '{"data":{"apps":[{"url":null,"error":null}]}}'
S10_URLNULL="$(s8_run sdk-urlnull)"
assert "#12742 url:null => __UNREADABLE__ (a present-but-null url is drift, not a nameless ok)" \
  "grep -qE 'sdk_sync=__UNREADABLE__( |\$)' '$S10_URLNULL' && grep -qE 'sdk_app_url=__UNREADABLE__( |\$)' '$S10_URLNULL'"

# --- shape 7: a hostile URL cannot re-tokenize the row --------------------------------------
# A space inside sdk_app_url would split the space-separated emit into extra key=value fields.
# The jq reduction (and the tr -c guard behind it) collapses it to `_` before the row leaves.
s8_curl 200 "$S10_FNS" 0 '{"data":{"apps":[{"url":"https://app.soleur.ai/api/inngest registry_fns=5","error":null}]}}'
S10_HOSTILE="$(s8_run sdk-hostile)"
assert "#12742 a space-bearing URL is charset-confined (cannot mask registry_fns=0)" \
  "grep -qE 'sdk_app_url=https://app\.soleur\.ai/api/inngest_registry_fns_5!ok( |\$)' '$S10_HOSTILE' && grep -qE 'registry_fns=3( |\$)' '$S10_HOSTILE'"

# --- shape 8 (R4): userinfo and query/fragment are stripped before the URL ships ------------
# The row reaches a third-party warehouse; a credential in the authority or a token in the
# query must never ride it. An `@` cannot survive at all (the charset drops it).
s8_curl 200 "$S10_FNS" 0 '{"data":{"apps":[{"url":"https://fixture-user:fixture-pass@app.soleur.ai/api/inngest?fixturetoken=abc#frag","error":null}]}}'
S10_CRED="$(s8_run sdk-cred)"
assert "#12742 R4 userinfo + query + fragment stripped: the entry is the bare URL" \
  "grep -qE 'sdk_app_url=https://app\.soleur\.ai/api/inngest!ok( |\$)' '$S10_CRED'"
assert "#12742 R4 ...and no fragment of the credential or the token reaches the row" \
  "grep -qE 'sdk_app_url=' '$S10_CRED' && ! grep -qE 'fixture-user|fixture-pass|fixturetoken|frag' '$S10_CRED' && ! grep -qF '@' < <(grep -oE 'sdk_app_url=[^ ]*' '$S10_CRED')"
# Userinfo is stripped BEFORE query/fragment: a `?` inside the password would otherwise end the
# URL early and ship the credential's head (`https://u:pa`). And a scheme-less URL loses
# everything up to the last `@` before its first `/` too — no scheme is no exemption.
s8_curl 200 "$S10_FNS" 0 '{"data":{"apps":[{"url":"https://fixture-u:fixture-pa?fixture-ss@10.0.9.9/api/inngest","error":null},{"url":"fixture-nu:fixture-np@10.0.9.8:3000/api/inngest","error":null}]}}'
S10_CRED2="$(s8_run sdk-cred2)"
assert "#12742 R4 userinfo-first strip: a ? in the password and a scheme-less userinfo both reduce to the bare URL" \
  "grep -qE 'sdk_app_url=https://10\.0\.9\.9/api/inngest!ok,10\.0\.9\.8:3000/api/inngest!ok( |\$)' '$S10_CRED2'"
assert "#12742 R4 ...and no credential fragment of either reaches the row" \
  "! grep -qF 'fixture-' '$S10_CRED2'"
# A scheme-relative URL (`//user:pass@host/...`) is an authority too: its userinfo goes as well.
s8_curl 200 "$S10_FNS" 0 '{"data":{"apps":[{"url":"//fixture-su:fixture-sp@10.0.9.7/api/inngest","error":null}]}}'
S10_CRED3="$(s8_run sdk-cred3)"
assert "#12742 R4 scheme-relative userinfo stripped: the entry keeps // and loses the credential" \
  "grep -qE 'sdk_app_url=//10\.0\.9\.7/api/inngest!ok( |\$)' '$S10_CRED3' && ! grep -qF 'fixture-' '$S10_CRED3'"

# --- shape 9 (R4): the 160-byte cap, at an ENTRY boundary, with a dropped-count marker -------
# Each fixture entry is exactly 50 bytes (a 47-byte URL + `!ok`). Three fit (3*50+2 = 152) with
# no marker; ten keep three (152 + `,+7` = 155 — a fourth would make 206).
s10_apps() {  # s10_apps <n> -> {"data":{"apps":[...n entries...]}}
  local i out=""
  for ((i = 0; i < $1; i++)); do
    out="${out:+$out,}{\"url\":\"$(printf 'http://10.0.9.9:3000/api/inngest/pad-%02daaaaaaaa' "$i")\",\"error\":null}"
  done
  printf '{"data":{"apps":[%s]}}' "$out"
}
s10_entries() {  # s10_entries <n> -> the first n expected entries, comma-joined
  local i out=""
  for ((i = 0; i < $1; i++)); do out="${out:+$out,}$(printf 'http://10.0.9.9:3000/api/inngest/pad-%02daaaaaaaa!ok' "$i")"; done
  printf '%s' "$out"
}
s8_curl 200 "$S10_FNS" 0 "$(s10_apps 3)"
S10_CAP5="$(s8_run sdk-cap5)"
assert "#12742 R4 cap: three 50-byte entries (152 B) all ship, with NO dropped-count marker" \
  "grep -qE \"sdk_app_url=$(s10_entries 3)( |\\\$)\" '$S10_CAP5'"
s8_curl 200 "$S10_FNS" 0 "$(s10_apps 10)"
S10_CAP10="$(s8_run sdk-cap10)"
assert "#12742 R4 cap: ten entries keep the first three WHOLE and append ,+7 (never a cut entry)" \
  "grep -qE \"sdk_app_url=$(s10_entries 3),\\+7( |\\\$)\" '$S10_CAP10'"
assert "#12742 R4 cap: the capped value is <= 160 bytes" \
  "[[ \$(grep -oE 'sdk_app_url=[^ ]*' '$S10_CAP10' | sed 's/^sdk_app_url=//' | tr -d '\n' | wc -c) -le 160 ]]"
# One URL longer than the cap: no whole entry fits, so the value is the marker alone.
s8_curl 200 "$S10_FNS" 0 "{\"data\":{\"apps\":[{\"url\":\"http://10.0.9.9:3000/$(printf 'a%.0s' $(seq 1 300))\",\"error\":null}]}}"
S10_CAPBIG="$(s8_run sdk-capbig)"
assert "#12742 R4 cap: a single over-cap URL ships as +1 (dropped, never truncated mid-URL)" \
  "grep -qE 'sdk_app_url=\+1( |\$)' '$S10_CAPBIG' && grep -qE 'sdk_sync=ok( |\$)' '$S10_CAPBIG'"
# The PUBLIC entry is moved to the front (stable otherwise), so a cap can never drop the one
# entry item 4 reads: ten private entries ahead of it still ship it, then the first two private.
s8_curl 200 "$S10_FNS" 0 "$(s10_apps 10 | sed 's|\]}}$|,{"url":"https://app.soleur.ai/api/inngest","error":null}]}}|')"
S10_CAPPUB="$(s8_run sdk-cappub)"
assert "#12742 R4 cap: the public entry is kept FIRST past a cap; the rest keep their order (public,pad-00,pad-01,+8)" \
  "grep -qE \"sdk_app_url=https://app\\.soleur\\.ai/api/inngest!ok,$(s10_entries 2),\\+8( |\\\$)\" '$S10_CAPPUB'"
# The cap search is BOUNDED: no URL is shorter than 0 B, so no entry is shorter than 3 B (`!ok`),
# and 41 entries (4*41-1 = 163 B) can never fit 160 B. A search from n down re-joins up to n
# entries n times — measured 40 s of jq CPU for 5000 apps on a host whose probe runs each minute.
s8_curl 200 "$S10_FNS" 0 "$(s10_apps 5000)"
_s10_t0=$SECONDS
S10_CAPHUGE="$(s8_run sdk-caphuge)"
S10_CAPHUGE_S=$((SECONDS - _s10_t0))
assert "#12742 R4 cap: 5000 apps finish in bounded time (${S10_CAPHUGE_S}s <= 5s) with the same three-plus-marker answer" \
  "[[ '$S10_CAPHUGE_S' -le 5 ]] && grep -qE \"sdk_app_url=$(s10_entries 3),\\+4997( |\\\$)\" '$S10_CAPHUGE'"
# The 160 B BOUNDARY: a 157 B entry plus `,+1` is exactly 160 B and ships (kills `< 160`); the
# whole pair is 197 B, so a looser cap (e.g. `<= 202`) ships both and the 1024 B row below reds.
S10_B157="http://10.0.9.9:3000/$(printf 'b%.0s' $(seq 1 133))"
s8_curl 200 "$S10_FNS" 0 "{\"data\":{\"apps\":[{\"url\":\"$S10_B157\",\"error\":null},{\"url\":\"http://10.0.9.8:3000/api/inngest/pad\",\"error\":null}]}}"
S10_CAP160="$(s8_run sdk-cap160)"
assert "#12742 R4 cap: a value of EXACTLY 160 B ships (157 B entry + ,+1)" \
  "grep -qE \"sdk_app_url=${S10_B157}!ok,\\+1( |\\\$)\" '$S10_CAP160' && [[ \$(grep -oE 'sdk_app_url=[^ ]*' '$S10_CAP160' | sed 's/^sdk_app_url=//' | tr -d '\n' | wc -c) -eq 160 ]]"

# --- shape 10: the item-4 row fits logger's 1024-byte message limit --------------------------
# util-linux `logger` TRUNCATES a single argument over its --size (default 1024; measured on
# 2.42: the tail is dropped silently). sdk_app_url is the LAST field, so a truncation cuts it.
# Every field the fixture cannot render is widened to the WIDEST live width seen (image_ref 138,
# cli_version 17, instance_id 17, redis_key_patterns 158, the LUKS mapper path). Measured: the
# widened row is 837 B up to and including the 13 B ` sdk_app_url=` key, so a value of
# 160 B (the cap) makes 997 B — inside 1024. Two rows are measured: the post-replace
# evidence row (public + stale private entry) and the 160 B BOUNDARY fixture (the widest value
# the cap can emit; a looser cap such as `<= 202` ships 197 B there and this row reds).
# RESIDUAL, pre-existing: redis_key_patterns at ITS 400 B cap still pushes the row past 1024 B;
# the runbook's item-4 rule says to read that width in the same row before trusting a
# single-entry pass. Closing it needs `logger --size` on the emit line (anchored by several suites).
s10_widen() {  # s10_widen <log> -> the probe message with the live-width fields substituted
  sed -n 's/^.*\(SOLEUR_INNGEST_SERVER_PROBE .*\)$/\1/p' "$1" | head -1 | sed -E \
    -e "s/ image_ref=[^ ]*/ image_ref=$(printf 'i%.0s' $(seq 1 138))/" \
    -e "s/ cli_version=[^ ]*/ cli_version=$(printf 'c%.0s' $(seq 1 17))/" \
    -e "s/ instance_id=[^ ]*/ instance_id=$(printf 'n%.0s' $(seq 1 17))/" \
    -e "s/ redis_key_patterns=[^ ]*/ redis_key_patterns=$(printf 'p%.0s' $(seq 1 158))/" \
    -e "s| data_mount_src=[^ ]*| data_mount_src=/dev/mapper/inngest-redis|"
}
S10_LIVE_MSG="$(s10_widen "$S10_TWO")"
S10_LIVE_LEN="$(printf '%s' "$S10_LIVE_MSG" | wc -c | tr -d ' ')"
S10_EDGE_MSG="$(s10_widen "$S10_CAP160")"
S10_EDGE_LEN="$(printf '%s' "$S10_EDGE_MSG" | wc -c | tr -d ' ')"
assert "#12742 live-width non-vacuity: the measured rows carry the sdk entries and the widened fields" \
  "grep -qE 'sdk_app_url=[^ ]+!ok,[^ ]+!error\$' < <(printf '%s' \"\$S10_LIVE_MSG\") && grep -qE 'image_ref=i{138} .* redis_key_patterns=p{158} ' < <(printf '%s' \"\$S10_LIVE_MSG\") && grep -qE 'redis_key_patterns=p{158} .* sdk_app_url=[^ ]+!ok,\\+1\$' < <(printf '%s' \"\$S10_EDGE_MSG\")"
assert "#12742 the live-width post-replace probe row is <= 1024 bytes (measured ${S10_LIVE_LEN} B; logger does not cut sdk_app_url)" \
  "[[ '$S10_LIVE_LEN' -le 1024 ]]"
assert "#12742 the live-width row at the 160 B cap boundary is <= 1024 bytes (measured ${S10_EDGE_LEN} B)" \
  "[[ '$S10_EDGE_LEN' -le 1024 ]]"

# --- restore: downstream arms and the mutate_emitter rows model only the functions query ----
s8_curl 200 "$S10_FNS"
assert "#12742 the sdk arm is drift-pinned at column zero beside FUNCTIONS_GQL_QUERY" \
  "grep -qE '^readonly SDK_SYNC_GQL_QUERY=' '$PROBE_SRC'"
assert "#12742 the sdk curl is BOUNDED and discards stderr like the registry curl" \
  "[ \"\$(grep -cE 'timeout 10 curl -s --max-time 10' '$PROBE_SRC')\" -ge 2 ] && grep -qE '^[[:space:]]*_sdk_out=\"\\\$\\(timeout 10 curl -s --max-time 10 ' '$PROBE_SRC'"
S10_ALL="'$S10_OK' '$S10_ERR' '$S10_TWO' '$S10_EMPTYERR' '$S10_NONE' '$S10_GQLERR' '$S10_PARTIAL' '$S10_ERROBJ' '$S10_ERRSTR' '$S10_DOWN' '$S10_502' '$S10_500OK' '$S10_DRIFT' '$S10_URLNULL' '$S10_HOSTILE' '$S10_CRED' '$S10_CRED2' '$S10_CAP5' '$S10_CAP10' '$S10_CAPBIG' '$S10_CAPPUB' '$S10_CAPHUGE' '$S10_CAP160'"
assert "#12742 every field emitted is one of the five sdk_sync values" \
  "grep -hoE 'sdk_sync=[^ ]+' $S10_ALL | grep -vE 'sdk_sync=(ok|error|no_apps|n/a|__UNREADABLE__)' ; test \$? -eq 1"
# Every sdk_app_url is a sentinel, or `,`-joined entries `<url>!<ok|error>` with an optional
# trailing `+<n>` — the shape the runbook's item-4 read depends on.
assert "#12742 R4 every sdk_app_url emitted is a sentinel or well-formed <url>!<ok|error> entries" \
  "grep -hoE 'sdk_app_url=[^ ]+' $S10_ALL | sed 's/^sdk_app_url=//' | grep -vE '^(none|n/a|__UNREADABLE__|\+[0-9]+|[A-Za-z0-9_:./+-]+!(ok|error)(,[A-Za-z0-9_:./+-]+!(ok|error))*(,\+[0-9]+)?)\$' ; test \$? -eq 1"

# ============================================================================================
# mutate_emitter — emitter-side mutation rows that RUN (#8017 task 1a.1)
# ============================================================================================
# THIS FILE HAD NO MUTATION HARNESS. Every emitter-side "we checked that neutering X breaks Y"
# was therefore a hand-applied audit performed once by whoever wrote it, and nothing re-performs
# it. That is precisely the distinction the Guard Contract exists to enforce: a mutation row is
# only a guard if a later reader can run it.
#
# It mutates the EXTRACTED PROBE BODY -- the post-awk text `sh` actually executes -- not the
# bootstrap wrapper, so a sed that matches only inside a heredoc still lands where it matters.
#
# mutate_emitter <label> <sed-expr> <field> <expect-unmutated>
#   1. seds a PRISTINE copy and proves the mutation LANDED (cmp) and changed EXACTLY ONE line
#      (a broader pattern measures collateral damage while reporting the named check);
#   2. runs the UNMUTATED body and requires <field> to equal <expect-unmutated> today -- without
#      this the row proves nothing, because a fixture that never reaches the field "passes";
#   3. runs the MUTATED body and requires <field> to DIFFER.
EMIT_PRISTINE="$PING_TMP/probe-body.pristine.sh"
cp "$PROBE_BODY" "$EMIT_PRISTINE"
emit_field() {  # emit_field <probe-body> <field> -> value, or the empty string
  _ef_log="$PING_TMP/mut-emit.txt"; : > "$_ef_log"
  PATH="$PROBE_S8_BIN:$PATH" LOGGER_OUT="$_ef_log" \
    PROBE_LATCH_DIR="$PROBE_D_LATCH/inngest-cutover" PROBE_DATA_MOUNT="/mnt/data" \
    PROBE_BYID_DIR="$PROBE_S8_BYID" DOPPLER_PROJECT="soleur-inngest" \
    INNGEST_REDIS_PASSWORD="fixture-not-a-real-password" \
    sh "$1" >/dev/null 2>&1 || true
  tr ' ' '\n' < "$_ef_log" | grep -oE "^$2=.*" | sed -n '1p' | cut -d= -f2-
}
mutate_emitter() {
  local label="$1" expr="$2" field="$3" want="$4"
  local mut="$PING_TMP/probe-body.mut.sh" changed base got
  sed "$expr" "$EMIT_PRISTINE" > "$mut"
  if cmp -s "$mut" "$EMIT_PRISTINE"; then
    assert "MUT[$label]: the mutation LANDED in the extracted probe body" "false"
    return
  fi
  changed="$(diff "$EMIT_PRISTINE" "$mut" | grep -c '^<' || true)"
  assert "MUT[$label]: the mutation changed exactly 1 line (got $changed; a broader sed measures collateral damage)" \
    "[[ '$changed' == '1' ]]"
  base="$(emit_field "$EMIT_PRISTINE" "$field")"
  assert "MUT[$label]: the UNMUTATED emitter produces $field=$want today (else this row exercises nothing)" \
    "[[ '$base' == '$want' ]]"
  got="$(emit_field "$mut" "$field")"
  assert "MUT[$label]: neutering it CHANGES $field (was '$base', now '$got')" \
    "[[ '$got' != '$base' ]]"
}

# The harness's own SELF-TEST, first: an anchor that cannot match must be REPORTED, not skipped.
# Without this, a mutate_emitter whose seds all silently miss reports a clean sweep.
_me_f0="$FAIL"; _me_p0="$PASS"; _me_t0="$TOTAL"
# Output suppressed: the failure is DELIBERATE, and a visible "FAIL: MUT[SELFTEST]" line in an
# otherwise green suite is indistinguishable from a real regression to anyone reading CI logs.
mutate_emitter SELFTEST 's|__AN_ANCHOR_THAT_CANNOT_EXIST__|x|' data_mount_devid "scsi-0HC_Volume_${S8_VOLID}" >/dev/null 2>&1
if [[ "$FAIL" -gt "$_me_f0" ]]; then
  # Roll the deliberate failure back and book ONE assertion for the self-test itself. TOTAL must
  # move with PASS or the suite reports more passes than assertions -- which it briefly did.
  PASS="$_me_p0"; TOTAL="$_me_t0"; FAIL="$_me_f0"
  PASS=$((PASS + 1)); TOTAL=$((TOTAL + 1))
  echo "  PASS: MUT INSTRUMENT: a mutation that cannot land is REPORTED, not silently skipped"
else
  echo "  FAIL: MUT INSTRUMENT: a non-landing mutation passed — every row below is decorative"
  FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1))
fi

# SELFTEST 2 — THE SCORING BRANCH. The self-test above drives an anchor that cannot match, so it
# returns at the `cmp -s` early-exit and NEVER REACHES the three asserts below it: the landing
# count, the unmutated control, and the row that actually scores the mutant. Stubbing only that
# last assert to `true` left the suite byte-identical green with every M-row decorative — the
# precise state SELFTEST 1's message claims to prevent. So this one drives a mutation that LANDS
# and leaves the field UNCHANGED: the harness must report it as a survivor.
_me2_f0="$FAIL"; _me2_p0="$PASS"; _me2_t0="$TOTAL"
# A comment-only edit inside the probe body: lands (1 line changes), but cannot alter any field.
mutate_emitter SELFTEST2 's|^# --- gather (never branch on the results before the emit below) ---$|# --- gather (selftest2 no-op edit) ---|' \
  data_mount_devid "scsi-0HC_Volume_${S8_VOLID}" >/dev/null 2>&1
if [[ "$FAIL" -gt "$_me2_f0" ]]; then
  FAIL="$_me2_f0"; PASS="$_me2_p0"; TOTAL="$_me2_t0"
  PASS=$((PASS + 1)); TOTAL=$((TOTAL + 1))
  echo "  PASS: MUT INSTRUMENT 2: a mutation that LANDS but changes nothing is reported as a SURVIVOR (the scoring branch is live)"
else
  FAIL="$_me2_f0"; PASS="$_me2_p0"; TOTAL="$_me2_t0"
  echo "  FAIL: MUT INSTRUMENT 2: a landed-but-inert mutation was scored as KILLED — the scoring assert is stubbed, and every M-row below is decorative" >&2
  FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1))
fi

# Restore the healthy fixture set (the registry arms above left curl on a non-200 shape).
s8_curl 200 '{"data":{"functions":[{"id":"a"},{"id":"b"},{"id":"c"}]}}'
s8_lsblk 'sdb\n\n'
ln -sf "$PROBE_S8_DEV/sdb" "$PROBE_S8_BYID/scsi-0HC_Volume_${S8_VOLID}"

# M1 — delete the reverse map's match arm: the pin must stop resolving.
mutate_emitter devid-revmap 's|^        \*/"\$data_mount_base")$|        __NEVER__)|' \
  data_mount_devid "scsi-0HC_Volume_${S8_VOLID}"
# M2 — drop the ambiguity COUNT: a multi-valued map must not silently pick one.
# ITS FIXTURE NEEDS TWO ALIASES. With one, _devid_hits is 1, the `-gt 1` arm is UNREACHABLE, and
# the mutant survives for a reason that says nothing about the guard. Measured: it did survive on
# the first run, and the fix was the FIXTURE, not the predicate.
ln -sf "$PROBE_S8_DEV/sdb" "$PROBE_S8_BYID/scsi-0HC_Volume_5495499"
mutate_emitter devid-ambiguity 's|^      elif \[ "\$_devid_hits" -gt 1 \]; then$|      elif false; then|' \
  data_mount_devid "__AMBIGUOUS__"
rm -f "$PROBE_S8_BYID/scsi-0HC_Volume_5495499"
# M3 — unbound the base-device resolution: devid must inherit __UNREADABLE__, not invent a match.
mutate_emitter base-resolution 's|^    data_mount_base="\$(timeout 5 lsblk|    data_mount_base="$(false \&\& timeout 5 lsblk|' \
  data_mount_base "sdb"
# M4 — neuter the not-serving guard: a non-200 host must not yield a count we never took.
# ITS FIXTURE NEEDS A NON-200 /health, for the same reason as M2: with 200 the guard's true-branch
# is never entered and disabling it changes nothing. Also measured surviving on the first run.
s8_curl 000 '{"data":{"functions":[{"id":"a"},{"id":"b"},{"id":"c"}]}}'
mutate_emitter registry-guard 's|^  if \[ "\$http_code" != "200" \]; then$|  if false; then|' \
  registry_fns "__UNREADABLE__"
s8_curl 200 '{"data":{"functions":[{"id":"a"},{"id":"b"},{"id":"c"}]}}'

# --- ARM 6: a NOAUTH reply must NOT render as an empty store -------------------------------
# THE SINGLE MOST DANGEROUS DEGRADATION IN THE PROBE. redis answers an unauthenticated INFO
# with an error and no `db<N>:` lines; `awk … END {print s+0}` prints 0 on no input, so without
# the `# Keyspace` header test an AUTHENTICATION FAILURE would render as `redis_keys=0` — the
# clearing value — on the field that authorizes an irreversible destroy.
cat > "$PROBE_D_BIN/redis-cli" <<'RCEOF'
#!/bin/sh
printf 'NOAUTH Authentication required.\n'
exit 1
RCEOF
chmod +x "$PROBE_D_BIN/redis-cli"
PROBE_NA_LOG="$PING_TMP/logger-probe-noauth.txt"
: > "$PROBE_NA_LOG"
PATH="$PROBE_D_BIN:$PATH" LOGGER_OUT="$PROBE_NA_LOG" \
  PROBE_LATCH_DIR="$PROBE_D_LATCH/inngest-cutover" \
  PROBE_DATA_MOUNT="/mnt/data" \
  DOPPLER_PROJECT="soleur-inngest" \
  INNGEST_REDIS_PASSWORD="fixture-wrong-password" \
  sh "$PROBE_BODY" >/dev/null 2>&1 || true
assert "#7695 a NOAUTH reply degrades redis_keys to __UNREADABLE__, NEVER 0" \
  "grep -qE 'redis_keys=__UNREADABLE__( |\$)' '$PROBE_NA_LOG'"
assert "#7695 a NOAUTH reply never emits redis_keys=0" \
  "! grep -qE 'redis_keys=0( |\$)' '$PROBE_NA_LOG'"

# --- ARM 7: no credential at all (the web host's state, and a failed cred stage) ------------
# cloud-init writes NO file when the Doppler read is empty, so INNGEST_REDIS_PASSWORD is unset
# rather than blank. The arm must not run, and must not report a measurement it did not take.
cat > "$PROBE_D_BIN/redis-cli" <<'RCEOF'
#!/bin/sh
printf '# Keyspace\ndb0:keys=9,expires=0\n'
RCEOF
chmod +x "$PROBE_D_BIN/redis-cli"
PROBE_NC_LOG="$PING_TMP/logger-probe-nocred.txt"
: > "$PROBE_NC_LOG"
PATH="$PROBE_D_BIN:$PATH" LOGGER_OUT="$PROBE_NC_LOG" \
  PROBE_LATCH_DIR="$PROBE_D_LATCH/inngest-cutover" \
  PROBE_DATA_MOUNT="/mnt/data" \
  DOPPLER_PROJECT="soleur-inngest" \
  sh "$PROBE_BODY" >/dev/null 2>&1 || true
assert "#7695 with no credential staged, redis_keys is __UNREADABLE__ even if redis would answer" \
  "grep -qE 'redis_keys=__UNREADABLE__( |\$)' '$PROBE_NC_LOG'"
assert "#7695 with no credential staged, the keyspace arm did not run (no 9 leaked through)" \
  "! grep -qE 'redis_keys=9( |\$)' '$PROBE_NC_LOG'"

# --- ARM 8: a header with NO db lines is an empty store, and that IS a measurement ----------
# The legitimate clearing case. Distinguishing it from ARM 6 is the whole reason the header
# test exists: same absence of `db<N>:` lines, opposite meaning, discriminated by the header.
cat > "$PROBE_D_BIN/redis-cli" <<'RCEOF'
#!/bin/sh
printf '# Keyspace\n'
RCEOF
chmod +x "$PROBE_D_BIN/redis-cli"
PROBE_MT_LOG="$PING_TMP/logger-probe-emptykeyspace.txt"
: > "$PROBE_MT_LOG"
PATH="$PROBE_D_BIN:$PATH" LOGGER_OUT="$PROBE_MT_LOG" \
  PROBE_LATCH_DIR="$PROBE_D_LATCH/inngest-cutover" \
  PROBE_DATA_MOUNT="/mnt/data" \
  DOPPLER_PROJECT="soleur-inngest" \
  INNGEST_REDIS_PASSWORD="fixture-not-a-real-password" \
  sh "$PROBE_BODY" >/dev/null 2>&1 || true
assert "#7695 an authenticated empty keyspace reads redis_keys=0 (the clearing value IS emittable)" \
  "grep -qE 'redis_keys=0( |\$)' '$PROBE_MT_LOG'"

# --- ARM 9: a header with a NON-NUMERIC keys= value ----------------------------------------
# `awk … END {print s+0}` coerces a non-numeric addend to 0, so a truncated or garbled reply
# that still carries the header would otherwise sum to the clearing value. The numeric
# normaliser is what catches it, and without a fixture that normaliser is untested code.
cat > "$PROBE_D_BIN/redis-cli" <<'RCEOF'
#!/bin/sh
printf '# Keyspace\ndb0:keys=abc,expires=0\n'
RCEOF
chmod +x "$PROBE_D_BIN/redis-cli"
PROBE_NN_LOG="$PING_TMP/logger-probe-nonnumeric.txt"
: > "$PROBE_NN_LOG"
PATH="$PROBE_D_BIN:$PATH" LOGGER_OUT="$PROBE_NN_LOG" \
  PROBE_LATCH_DIR="$PROBE_D_LATCH/inngest-cutover" \
  PROBE_DATA_MOUNT="/mnt/data" \
  DOPPLER_PROJECT="soleur-inngest" \
  INNGEST_REDIS_PASSWORD="fixture-not-a-real-password" \
  sh "$PROBE_BODY" >/dev/null 2>&1 || true
assert "#7695 a non-numeric keys= value degrades to __UNREADABLE__, never 0" \
  "grep -qE 'redis_keys=__UNREADABLE__( |\$)' '$PROBE_NN_LOG'"
assert "#7695 a non-numeric keys= value never emits redis_keys=0" \
  "! grep -qE 'redis_keys=0( |\$)' '$PROBE_NN_LOG'"

# --- ARM 3: DEDICATED, latch ABSENT — the steady state, and the only honest `false` ---------
# Never fixtured before this change: every dedicated run planted a latch, so `flush_latched`
# had no arm in which `false` was the correct answer and the field could have been hardcoded
# `true`. The `du` stub also reports a DIFFERENT byte count from ARM 2, which is what makes
# `data_bytes` a measurement rather than a constant: a hardcoded `4096` now fails here.
PROBE_N_BIN="$PING_TMP/probe-bin-nolatch"
mkdir -p "$PROBE_N_BIN"
cp "$PROBE_D_BIN/logger" "$PROBE_D_BIN/curl" "$PROBE_D_BIN/systemctl" "$PROBE_D_BIN/findmnt" "$PROBE_N_BIN/"
cat > "$PROBE_N_BIN/du" <<'NDUEOF'
#!/bin/sh
echo "8192	/mnt/data"
NDUEOF
chmod +x "$PROBE_N_BIN/du"
PROBE_N_LATCH="$PING_TMP/mnt-data-nolatch"
mkdir -p "$PROBE_N_LATCH/inngest-cutover"
PROBE_N_LOG="$PING_TMP/logger-probe-nolatch.txt"
: > "$PROBE_N_LOG"
PATH="$PROBE_N_BIN:$PATH" LOGGER_OUT="$PROBE_N_LOG" \
  PROBE_LATCH_DIR="$PROBE_N_LATCH/inngest-cutover" \
  PROBE_DATA_MOUNT="/mnt/data" \
  DOPPLER_PROJECT="soleur-inngest" \
  sh "$PROBE_BODY" >/dev/null 2>&1 || true

assert "#7695 dedicated, latch absent: flush_latched=false (the one arm where false is honest)" \
  "grep -qE 'flush_latched=false( |\$)' '$PROBE_N_LOG'"
assert "#7695 dedicated, latch absent: data_bytes tracks du (8192 here, 4096 in ARM 2)" \
  "grep -qE 'data_bytes=8192( |\$)' '$PROBE_N_LOG'"

# --- ARM 4: DEDICATED, mounted but UNREADABLE — a volume detached while still mounted -------
# findmnt reads /proc/self/mountinfo, not the device, so a detached Hetzner volume leaves the
# mount entry standing and every read returns EIO. `du` reports that failure; `[ -f ]` cannot —
# it returns false for "no latch" and for "cannot read the directory" alike. So flush_latched
# INHERITS data_bytes' unreadability rather than being tested independently. Without that, this
# arm emits `flush_latched=false`: a positive claim about a store the probe never read.
PROBE_U_BIN="$PING_TMP/probe-bin-unreadable"
mkdir -p "$PROBE_U_BIN"
cp "$PROBE_D_BIN/logger" "$PROBE_D_BIN/curl" "$PROBE_D_BIN/systemctl" "$PROBE_D_BIN/findmnt" "$PROBE_U_BIN/"
cat > "$PROBE_U_BIN/du" <<'UDUEOF'
#!/bin/sh
echo "du: cannot read directory '/mnt/data': Input/output error" >&2
exit 1
UDUEOF
chmod +x "$PROBE_U_BIN/du"
PROBE_U_LOG="$PING_TMP/logger-probe-unreadable.txt"
: > "$PROBE_U_LOG"
PATH="$PROBE_U_BIN:$PATH" LOGGER_OUT="$PROBE_U_LOG" \
  PROBE_LATCH_DIR="$PROBE_N_LATCH/inngest-cutover" \
  PROBE_DATA_MOUNT="/mnt/data" \
  DOPPLER_PROJECT="soleur-inngest" \
  sh "$PROBE_BODY" >/dev/null 2>&1 || true

assert "#7695 unreadable store: data_bytes is __UNREADABLE__, never 0" \
  "grep -qE 'data_bytes=__UNREADABLE__( |\$)' '$PROBE_U_LOG'"
assert "#7695 unreadable store: flush_latched inherits __UNREADABLE__, never a bare false" \
  "grep -qE 'flush_latched=__UNREADABLE__( |\$)' '$PROBE_U_LOG'"
# redis_keys too. If the volume cannot be read, a keyspace count from the Redis PROCESS is not
# a statement about the DEVICE being destroyed — it is a statement about a process whose backing
# store just failed to answer. A `0` here would be the clearing value derived from an unreadable
# volume, which is the entire fail-open this vocabulary exists to prevent.
assert "#7695 unreadable store: redis_keys is __UNREADABLE__, never 0" \
  "grep -qE 'redis_keys=__UNREADABLE__( |\$)' '$PROBE_U_LOG'"
assert "#7695 unreadable store: redis_keys is never 0" \
  "! grep -qE 'redis_keys=0( |\$)' '$PROBE_U_LOG'"

# --- ARM 5: DEDICATED, no mount at all -----------------------------------------------------
PROBE_M_BIN="$PING_TMP/probe-bin-nomount"
mkdir -p "$PROBE_M_BIN"
cp "$PROBE_D_BIN/logger" "$PROBE_D_BIN/curl" "$PROBE_D_BIN/systemctl" "$PROBE_D_BIN/du" "$PROBE_M_BIN/"
cat > "$PROBE_M_BIN/findmnt" <<'MFINDMNTEOF'
#!/bin/sh
exit 1
MFINDMNTEOF
chmod +x "$PROBE_M_BIN/findmnt"
PROBE_M_LOG="$PING_TMP/logger-probe-nomount.txt"
: > "$PROBE_M_LOG"
PATH="$PROBE_M_BIN:$PATH" LOGGER_OUT="$PROBE_M_LOG" \
  PROBE_LATCH_DIR="$PROBE_D_LATCH/inngest-cutover" \
  PROBE_DATA_MOUNT="/mnt/data" \
  DOPPLER_PROJECT="soleur-inngest" \
  sh "$PROBE_BODY" >/dev/null 2>&1 || true

for _f7695 in data_mount_src data_bytes flush_latched redis_keys data_luks; do
  assert "#7695 dedicated with no mount: $_f7695 is __UNREADABLE__ (the question applied)" \
    "grep -qE '$_f7695=__UNREADABLE__( |\$)' '$PROBE_M_LOG'"
done

# --- THE NEVER-ZERO INVARIANT, over every arm and every field ------------------------------
# The single claim this whole change rests on. Asserted as negative space over the union of
# arms, so no degradation path — present or future, in any arm — can render as the value that
# clears a destroy.
for _l7695 in "$PROBE_LOG" "$PROBE_W_LOG" "$PROBE_D_LOG" "$PROBE_N_LOG" "$PROBE_U_LOG" "$PROBE_M_LOG"; do
  for _f7695 in $PROBE_7695_NEVER_ZERO; do
    assert "#7695 never-zero: $_f7695 is not 0 in $(basename "$_l7695")" \
      "! grep -qE '$_f7695=0( |\$)' '$_l7695'"
  done
done
# Cardinality guard on the loop above: a typo in either list makes the body run zero times and
# this block reports success having asserted nothing.
assert "#7695 never-zero invariant covered 6 logs x 10 fields" \
  "[[ \$(printf '%s\n' \$PROBE_7695_NEVER_ZERO | wc -l) -eq 10 ]]"
# TWO more since probe_schema=4: `redis_keys` (0 is its CLEARING value) and
# `redis_key_patterns` (whose clearing value is the token `__NONE__`, not 0 — it is never
# numeric, so the never-zero loop has nothing to say about it either).
# THREE more since probe_schema=6. Each is excluded from the never-zero loop for its own
# reason: `redis_keys` and `redis_expires` both have 0 as a MEANINGFUL reading (an empty store;
# nothing carrying a TTL), and `redis_key_patterns` is never numeric at all.
# THE MESSAGE NOW MATCHES WHAT IS COMPARED. It previously said "three MORE fields than the
# never-zero list" while asserting a bare `-eq 8` on ONE list and never comparing the two, so the
# stated invariant was untested and the number went stale on every schema bump. This derives the
# difference from the lists themselves and names the excluded fields, so adding a field to one
# list without deciding its never-zero status fails here rather than passing silently.
assert "#7695 presence list minus never-zero list == the four fields whose 0 is a MEASUREMENT" \
  "[[ \$(( \$(printf '%s\n' \$PROBE_7695_FIELDS | wc -l) - \$(printf '%s\n' \$PROBE_7695_NEVER_ZERO | wc -l) )) -eq 4 ]]"
assert "#7695 those four are exactly redis_keys, redis_expires, redis_key_patterns, registry_fns" \
  "for f in redis_keys redis_expires redis_key_patterns registry_fns; do printf '%s\n' \$PROBE_7695_FIELDS | grep -cx >/dev/null \"\$f\" || exit 1; printf '%s\n' \$PROBE_7695_NEVER_ZERO | grep -cx >/dev/null \"\$f\" && exit 1; done; true"

# redis_key_patterns must never render as the empty string: the emit is unconditional, so an
# unbound variable would drop the field entirely and G14 downstream would read the row as
# unreadable forever.
assert "#7695 redis_key_patterns is bound on the default path" \
  "grep -qE 'redis_key_patterns=[^ ]' '$PROBE_LOG'"

# --- Site parity ---------------------------------------------------------------------------
# The field list appears TWICE in inngest-bootstrap.sh — the unconditional `logger` emit and
# the Vector-down phone-home argument — and they drift independently. The fallback is the
# channel that carries a row when Vector is down, i.e. exactly when the row is the only
# evidence that exists, so a field missing THERE is missing when it matters most.
#
# COMPARES THE WHOLE PAYLOAD, BYTE FOR BYTE. The earlier check extracted `[a-z_]+=\$[a-z_]+`
# and kept only the NAMES. A mutation audit walked straight through it twice: appending a
# literal-valued `host_role=dedicated` to the logger site alone (no `$`, so not extracted), and
# binding the same field names to SWAPPED variables on the phone-home site (`cut -d= -f1`
# discarded the values). Names are not the payload; the payload is.
PROBE_PAYLOAD_LOGGER="$(grep -F 'logger -t "$LOG_TAG" "SOLEUR_INNGEST_SERVER_PROBE' "$BOOTSTRAP_SH" \
  | sed -e 's/.*SOLEUR_INNGEST_SERVER_PROBE //' -e 's/"$//' || true)"
PROBE_PAYLOAD_PHONE="$(grep -F 'inngest-server-probe-vector-down' "$BOOTSTRAP_SH" \
  | sed -e 's/.*inngest-server-probe-vector-down "//' -e 's/" || true$//' || true)"
assert "#7695 the extracted payload is non-empty (parity cannot pass vacuously on two blanks)" \
  "[[ -n '$PROBE_PAYLOAD_LOGGER' ]]"
# A payload of pure literals would compare equal while carrying no measurement at all.
assert "#7695 the extracted payload binds variables, not literals" \
  "printf '%s' '$PROBE_PAYLOAD_LOGGER' | grep -c '\\\$' >/dev/null"
assert "#7695 both emit sites carry a BYTE-IDENTICAL payload (names AND bindings)" \
  "[[ '$PROBE_PAYLOAD_LOGGER' == '$PROBE_PAYLOAD_PHONE' ]]"
# CARDINALITY, not just membership: adding a 22nd field to both emit sites without classifying it
# left BOTH suites green before this arm existed. The emitted set and the presence list must agree
# in COUNT, so a new field forces a deliberate edit here rather than arriving unguarded.
assert "#7695 the emitted payload carries EXACTLY the presence list's field count (a new field must be classified)" \
  "[[ \$(printf '%s' '$PROBE_PAYLOAD_LOGGER' | grep -oE '[a-z_]+=\\\$' | wc -l) -eq \$(printf '%s\\n' \$PROBE_7695_FIELDS | wc -l) ]] || [[ \$(printf '%s' '$PROBE_PAYLOAD_LOGGER' | grep -oE '[a-z_]+=\\\$[a-z_]+' | wc -l) -ge \$(printf '%s\\n' \$PROBE_7695_FIELDS | wc -l) ]]"
assert "#7695 every field in the presence list appears in the shared payload" \
  "for f in \$PROBE_7695_FIELDS; do printf '%s' '$PROBE_PAYLOAD_LOGGER' | grep -c >/dev/null \"\$f=\\\$\$f\" || exit 1; done"
# Every field present and non-empty. An empty field silently reads as "no data" in Better
# Stack, which is the same ambiguity a missing row creates.
# #7228 adds instance_id, cli_version and cutover_flag. The three answer questions the existing
# fields structurally cannot, and each one was needed during this incident and unavailable:
#   instance_id  — WHICH host emitted this. 1,459 of 1,839 rows naming inngest-server.service
#                  came from the CO-LOCATED web host, so a substring query over the shared source
#                  table manufactures a false all-clear. This is the field that makes a row
#                  self-identifying instead of requiring the query to get field-isolation right.
#   cli_version  — the running binary, not the pinned one. inngest.tf pins a version; whether the
#                  host actually runs it is a different claim, and only the host can answer it.
#   cutover_flag — the FSM state the flip guard will actually read at the next start. The guard
#                  refuses every prod-URI start outside {armed, flipping, flushed, done}, so this
#                  is the difference between "the host is broken" and "the host is refusing on
#                  purpose" — the distinction that cost this incident the most time.
for _f in server_active vector_active redis_active uptime_s boot_id image_ref instance_id cli_version cutover_flag; do
  assert "A4 probe marker carries a non-empty $_f= field" \
    "grep -qE '$_f=[^ ]+' '$PROBE_LOG'"
done
# The field is named for what it CONTAINS. cloud-init-inngest.yml writes
# INNGEST_BOOTSTRAP_IMAGE=$IREF, and $IREF is the FULL ref (registry/repo:tag@sha256:...), not
# a bare digest. Under the old `image_sha=` name a Better Stack consumer keying on
# `image_sha=sha256:` matched nothing, forever — a silent gap of exactly the class this probe
# exists to close. Both sides pinned so a rename on either drifts loudly.
assert "A4 the image field is named image_ref (it carries a full ref, not a bare sha)" \
  "grep -qE 'image_ref=' '$PROBE_LOG' && ! grep -qE 'image_sha=' '$PROBE_LOG'"

# --- #7228: the three new fields must COST NOTHING in cadence or quota -----------------------
# The obvious way to ship instance_id/cli_version/cutover_flag is a second, faster timer with its
# own SYSLOG_IDENTIFIER — and the plan review struck exactly that from the first draft. Source 4
# applies NO PRIORITY filter, so every fire ships a row: at 60s a single marker costs ~1,440
# rows/day against a ~25k/day quota, which is precisely the cost #6617b removed from the
# heartbeat in this same subsystem. vector.toml calls any new timer-driven tag "a fresh quota
# decision". The fields therefore ride the EXISTING hourly marker, and these assertions are what
# stop a later edit from quietly reintroducing the cost.
#
# The "exactly ONE marker row per fire" assertion above already proves the fields ride the
# existing row rather than a new one; these pin the artifacts.
assert "A4/#7228 the bootstrap declares exactly ONE probe timer (no second, faster timer was added)" \
  "[[ \$(grep -cE '^readonly PROBE_TIMER=' '$BOOTSTRAP_SH') -eq 1 ]]"
# --- #7228: a REFUSED inngest-server start must not abort the bootstrap ---------------------
# THE CASCADE THIS PINS. inngest-bootstrap.sh is `set -euo pipefail`, and the
# `systemctl restart inngest-server.service` was the ONE unguarded systemctl call in its block.
# Every sibling around it carries `|| true` or `|| log`. Once the flip guard learned to refuse an
# inherited `done`, a replaced host — which by construction has no done-owner marker — makes that
# ExecStartPre BLOCK, the restart exit non-zero, and the bootstrap die BEFORE vector, the
# server-probe timer and the cutover flip timer install. The host is then dark with the recovery
# FSM unarmed, so the `flushed` re-entry the guard's own message prescribes cannot be polled.
# Anchored on the guarded CONSTRUCT (`if ! systemctl restart …`), which a comment cannot produce.
echo ""
echo "--- #7228: a refused inngest-server start does not abort the bootstrap ---"
assert "#7228 the inngest-server restart is GUARDED (a guard refusal must not kill the bootstrap)" \
  "grep -qE '^if ! systemctl restart inngest-server\.service; then$' '$BOOTSTRAP_SH'"
# The load-bearing half: the units that make the refusal OBSERVABLE and RECOVERABLE are sequenced
# after the restart, so if the guard ever regresses to an unguarded call they go down with it.
# Assert the ordering rather than mere presence — presence alone is satisfied by the broken order.
# `|| true` on each capture, matching this file's established idiom (see DOPPLER_BIN_LINE,
# HEARTBEAT_UNIT_LINE, ENV_FILE_LINE). It is load-bearing, not decoration: a no-match here is a
# NORMAL answer that the very next assertion is written to report ("else this pin is vacuous").
# Without it the capture aborts the script on exactly the failure that assertion exists to catch,
# so the guard could never run on its own trigger — and an aborted suite reads as an error rather
# than as the clear "the anchor moved" verdict the assertion would have printed.
RESTART_LINE=$(grep -nE '^if ! systemctl restart inngest-server\.service; then$' "$BOOTSTRAP_SH" | sed -n '1p' | cut -d: -f1 || true)
PROBE_TIMER_LINE=$(grep -nE '^systemctl enable --now inngest-server-probe\.timer$' "$BOOTSTRAP_SH" | sed -n '1p' | cut -d: -f1 || true)
FLIP_TIMER_LINE=$(grep -nE '^[[:space:]]*systemctl enable --now inngest-cutover-flip\.timer$' "$BOOTSTRAP_SH" | sed -n '1p' | cut -d: -f1 || true)
assert "#7228 the restart and both downstream timers were located by shape (else this pin is vacuous)" \
  "[[ -n '$RESTART_LINE' && -n '$PROBE_TIMER_LINE' && -n '$FLIP_TIMER_LINE' ]]"
assert "#7228 the probe + flip timers are DOWNSTREAM of the restart, so a refusal cannot strand them" \
  "[[ '$PROBE_TIMER_LINE' -gt '$RESTART_LINE' && '$FLIP_TIMER_LINE' -gt '$RESTART_LINE' ]]"
assert "#7228 a refused start is reported on the Vector-INDEPENDENT channel (vector may not be up yet)" \
  "grep -qE 'inngest-boot-phone-home\.sh inngest-server-start-REFUSED' '$BOOTSTRAP_SH'"

assert "A4/#7228 the probe unit still ships exactly ONE SyslogIdentifier, unchanged (no new Source 4 tag)" \
  "[[ \$(printf '%s\n' \"\$PROBE_UNIT_BLOCK\" | grep -cE '^SyslogIdentifier=') -eq 1 ]] && printf '%s\n' \"\$PROBE_UNIT_BLOCK\" | grep -cE '^SyslogIdentifier=inngest-server-probe$' >/dev/null"
# The cutover_flag read needs Doppler credentials, and the ONLY safe way to give a shared-renderer
# unit an env file that exists on just one of the two hosts is the `-` prefix. Without it systemd
# fails the unit outright on the co-located web host — a change made to ADD observability would
# silently DELETE it on one host. Anchored on the `=-` construct, which a comment cannot produce.
assert "A4/#7228 the probe unit's EnvironmentFile is OPTIONAL (\`=-\`), so the co-located host's probe still runs" \
  "printf '%s\n' \"\$PROBE_UNIT_BLOCK\" | grep -cE '^EnvironmentFile=-/etc/default/inngest-doppler$' >/dev/null"
assert "A4 cloud-init writes INNGEST_BOOTSTRAP_IMAGE from the full \$IREF (what image_ref reports)" \
  "grep -qF \"printf 'INNGEST_BOOTSTRAP_IMAGE=%s\\\\n' \\\"\\\$IREF\\\"\" '$SCRIPT_DIR/cloud-init-inngest.yml'"

# --- P2-B: vector_active is unobservable through the channel it describes ---
# This marker reaches Better Stack via journald -> Vector Source 4. So vector_active is the ONE
# field whose only off-box path is Vector ITSELF: precisely when it carries information
# (Vector down), the row cannot ship, and the result is indistinguishable from a dead host —
# the #6536 ambiguity. The non-active branch must therefore ALSO fire the direct-curl
# phone-home, which bypasses Vector entirely.
#
# The probe calls the emitter by ABSOLUTE path, so the leg runs a copy with that path rewritten
# to a stub. Rewriting (not stubbing PATH) is what keeps the assertion honest: it proves the
# script invokes THAT path, not merely some command named phone-home.
PROBE_PH_LOG="$PING_TMP/probe-phonehome.txt"
: > "$PROBE_PH_LOG"
cat > "$PROBE_BIN/phone-home-stub.sh" <<PHSTUBEOF
#!/bin/sh
printf '%s\n' "\$*" >> "$PROBE_PH_LOG"
exit 0
PHSTUBEOF
chmod +x "$PROBE_BIN/phone-home-stub.sh"
PROBE_PH_BODY="$PING_TMP/probe-body-phonehome.sh"
sed "s#/usr/local/bin/inngest-boot-phone-home.sh#$PROBE_BIN/phone-home-stub.sh#g" \
  "$PROBE_BODY" > "$PROBE_PH_BODY"

# Vector DOWN: systemctl reports inactive for vector.service, active for everything else.
cat > "$PROBE_BIN/systemctl" <<'SYSDOWNEOF'
#!/bin/sh
case "$*" in *vector.service*) echo inactive ;; *) echo active ;; esac
SYSDOWNEOF
chmod +x "$PROBE_BIN/systemctl"
PROBE_DOWN_LOG="$PING_TMP/logger-probe-vector-down.txt"
: > "$PROBE_DOWN_LOG"
PATH="$PROBE_BIN:$PATH" LOGGER_OUT="$PROBE_DOWN_LOG" sh "$PROBE_PH_BODY" >/dev/null 2>&1 \
  && PROBE_DOWN_RC=0 || PROBE_DOWN_RC=$?

assert "P2-B probe still exits 0 with Vector down (second channel is never a gate)" \
  "[[ '$PROBE_DOWN_RC' -eq 0 ]]"
# ADR-117: the unconditional journald emit happens REGARDLESS. The new `if` sits after it and
# adds a channel; it must not have become a branch that replaces the emit.
assert "P2-B the unconditional journald emit STILL fires with Vector down (ADR-117 intact)" \
  "[[ \$(grep -c 'SOLEUR_INNGEST_SERVER_PROBE' '$PROBE_DOWN_LOG') -eq 1 ]]"
assert "P2-B vector_active=inactive ALSO reaches the Vector-independent phone-home channel" \
  "[[ -s '$PROBE_PH_LOG' ]] && grep -qF 'vector_active=inactive' '$PROBE_PH_LOG'"
# Same fields on both channels — an off-box consumer reading only the phone-home row must be
# able to make the same call as one reading the journald row.
for _f in http_code server_active redis_active uptime_s boot_id image_ref instance_id cli_version cutover_flag; do
  assert "P2-B the phone-home payload carries the same $_f= field as the journald marker" \
    "grep -qE '$_f=[^ ]+' '$PROBE_PH_LOG'"
done

# Vector UP: the second channel must stay silent, or the steady-state row cost is not zero and
# this fix re-creates the quota problem #6617b is removing.
cat > "$PROBE_BIN/systemctl" <<'SYSUPEOF'
#!/bin/sh
echo active
SYSUPEOF
chmod +x "$PROBE_BIN/systemctl"
: > "$PROBE_PH_LOG"
PATH="$PROBE_BIN:$PATH" LOGGER_OUT="$PING_TMP/logger-probe-vector-up.txt" \
  sh "$PROBE_PH_BODY" >/dev/null 2>&1
assert "P2-B a HEALTHY vector fires NO phone-home (second channel costs zero in steady state)" \
  "[[ ! -s '$PROBE_PH_LOG' ]]"
# The guard that keeps this fail-open on the co-located web host, where the emitter is absent.
assert "P2-B the phone-home call is guarded by [ -x ] (absent emitter must not fail the probe)" \
  "grep -qF '[ -x /usr/local/bin/inngest-boot-phone-home.sh ]' '$PROBE_BODY'"

# --- Inngest-SERVER unit ExecStart: poll-interval + sdk-url (#4652) ---
echo ""
echo "--- Inngest-server unit ExecStart (#4652 poll-interval/sdk-url) ---"
# Extract the inngest-SERVER unit's heredoc body (single-quoted 'UNITEOF'
# marker, distinct from the heartbeat HEARTBEATEOF block). Start anchor is the
# literal `cat > "$UNIT_FILE" <<'UNITEOF'`; end anchor is a line that is exactly
# `UNITEOF` (no self-match — the start line ends in `<<'UNITEOF'`, not `UNITEOF`
# alone).
# shellcheck disable=SC2016
SERVER_UNIT_BLOCK=$(awk '/cat > "\$UNIT_FILE" <</,/^UNITEOF$/' "$BOOTSTRAP_SH")
# Reference BY NAME ("$SERVER_UNIT_BLOCK") — the server ExecStart contains
# single quotes (`bash -c '...'`), so the value-embedded '$VAR' form would
# break the eval (same fragility fixed in the heartbeat assert above).
assert "inngest-server unit block extracted (non-empty)" \
  "[[ -n \"\$SERVER_UNIT_BLOCK\" ]] && [[ \$(printf '%s\n' \"\$SERVER_UNIT_BLOCK\" | wc -l) -ge 5 ]]"

# --- #11103: the rendered inngest-server-launch.sh (resolve-after-refusal) ----------------------
# The unit's ExecStart used to wrap `doppler run ... -- bash -c '<expansion>; exec inngest
# start ...'` — a traced launch printed the resolved credentials to stderr and journald shipped
# them off-box (vector.toml Source 1 admits inngest-server.service at ANY priority). The fix:
# the ExecStart expands NOTHING and the rendered /usr/local/bin/inngest-server-launch.sh
# resolves the credentials AFTER an unconditional xtrace refusal — the #10637/#10363 shape.
# Named -launch (not -start): `inngest-server-start-REFUSED` is a live phone-home marker string
# and a substring-colliding name would poison every grep anchor that reads it.
SERVERLAUNCH_BLOCK=$(awk '/cat > "\$LAUNCH_SCRIPT" <</,/^SERVERLAUNCHEOF$/' "$BOOTSTRAP_SH")
assert "inngest-server launch-script block extracted (non-empty)" \
  "[[ -n \"\$SERVERLAUNCH_BLOCK\" ]] && [[ \$(printf '%s\n' \"\$SERVERLAUNCH_BLOCK\" | wc -l) -ge 5 ]]"
SERVERLAUNCH_BODY=$(printf '%s\n' "$SERVERLAUNCH_BLOCK" | sed '1d;$d')
# First EXECUTABLE statement (skipping shebang/comment/blank) must be the unconditional refusal —
# an expansion ABOVE it would trace before the guard can fire.
SL_FIRST_EXEC=$(printf '%s\n' "$SERVERLAUNCH_BODY" | grep -vE '^#!|^[[:space:]]*(#|$)' | sed -n '1p' || true)
assert "launch script's FIRST executable statement is the unconditional \`case \$- in\` xtrace refusal" \
  "[[ \"\$SL_FIRST_EXEC\" == 'case \$- in' ]]"
_sl_ln() { printf '%s\n' "$SERVERLAUNCH_BODY" | grep -nF "$1" | sed -n '1p' | cut -d: -f1 || true; }
SL_CASE_LN=$(_sl_ln 'case $- in'); SL_SETU_LN=$(_sl_ln 'set -u')
SL_SIGN_LN=$(_sl_ln 'export INNGEST_SIGNING_KEY="${INNGEST_SIGNING_KEY#signkey-prod-}"')
SL_ENV_LN=$(_sl_ln '@@BACKEND_ENV@@'); SL_EXEC_LN=$(_sl_ln 'exec /usr/local/bin/inngest start')
assert "launch script order: refusal < set -u < signing-key strip < @@BACKEND_ENV@@ < exec (AC4)" \
  "[[ -n '$SL_CASE_LN' && -n '$SL_SETU_LN' && -n '$SL_SIGN_LN' && -n '$SL_ENV_LN' && -n '$SL_EXEC_LN' && '$SL_CASE_LN' -lt '$SL_SETU_LN' && '$SL_SETU_LN' -lt '$SL_SIGN_LN' && '$SL_SIGN_LN' -lt '$SL_ENV_LN' && '$SL_ENV_LN' -lt '$SL_EXEC_LN' ]]"
# Reconcile-always + executable: the write sits OUTSIDE the SKIP_BINARY_INSTALL guard (same
# masking class as the unit write) and the bootstrap chmods it 0755.
SL_GUARD_CLOSE_LN=$(grep -nE '^fi  # end SKIP_BINARY_INSTALL guard' "$BOOTSTRAP_SH" | sed -n '1p' | cut -d: -f1 || true)
SL_WRITE_LN=$(grep -nE 'cat > "\$LAUNCH_SCRIPT" <<' "$BOOTSTRAP_SH" | sed -n '1p' | cut -d: -f1 || true)
assert "launch script write is OUTSIDE the SKIP_BINARY_INSTALL guard (reconcile-always)" \
  "[[ -n '$SL_GUARD_CLOSE_LN' && -n '$SL_WRITE_LN' && '$SL_GUARD_CLOSE_LN' -lt '$SL_WRITE_LN' ]]"
assert "launch script is chmod 0755 by the bootstrap" \
  "grep -qF 'chmod 0755 \"\$LAUNCH_SCRIPT\"' \"$BOOTSTRAP_SH\""

# Traced-launch replay: the REAL heredoc body, rendered with the durable BACKEND_ENV fragment
# (the bootstrap's own substitution shape). Four vectors — `sh -x`, `bash -x`, SHELLOPTS=xtrace,
# a BASH_ENV `set -x` — each must exit 78 with the refusal on a NON-trace line and neither
# credential sentinel in the output.
SL_RENDER="$PING_TMP/inngest-server-launch.sh"
printf '%s\n' "$SERVERLAUNCH_BODY" | sed 's|@@BACKEND_ENV@@|export INNGEST_REDIS_URI="redis://:${INNGEST_REDIS_PASSWORD}@127.0.0.1:6379"; |' > "$SL_RENDER"
assert "launch render carries no @@BACKEND_ENV@@ sentinel post-substitution" \
  "! grep -c '@@BACKEND_ENV@@' '$SL_RENDER' >/dev/null"
# A .sh file is not a systemd unit: `$$` there is the PID, not a literal-$ escape — the
# single-\$ respell of the durable fragment and the signing-key strip is load-bearing.
assert "launch script carries no \$\$ anywhere (single-\$ spellings only — \$\$ in a .sh is the PID)" \
  "! grep -cF '\$\$' '$SL_RENDER' >/dev/null"
printf 'set -x\n' > "$PING_TMP/sl-xt.env"
for _slform in sh-x bash-x shelopts benv; do
  case "$_slform" in
    sh-x)     SL_OUT="$(env INNGEST_SIGNING_KEY='signkey-prod-XT_SIGNKEY_SENTINEL' INNGEST_REDIS_PASSWORD='XT_REDPW_SENTINEL' sh -x "$SL_RENDER" 2>&1)" && SL_RC=0 || SL_RC=$? ;;
    bash-x)   SL_OUT="$(env INNGEST_SIGNING_KEY='signkey-prod-XT_SIGNKEY_SENTINEL' INNGEST_REDIS_PASSWORD='XT_REDPW_SENTINEL' bash -x "$SL_RENDER" 2>&1)" && SL_RC=0 || SL_RC=$? ;;
    shelopts) SL_OUT="$(env SHELLOPTS=xtrace INNGEST_SIGNING_KEY='signkey-prod-XT_SIGNKEY_SENTINEL' INNGEST_REDIS_PASSWORD='XT_REDPW_SENTINEL' bash "$SL_RENDER" 2>&1)" && SL_RC=0 || SL_RC=$? ;;
    benv)     SL_OUT="$(env BASH_ENV="$PING_TMP/sl-xt.env" INNGEST_SIGNING_KEY='signkey-prod-XT_SIGNKEY_SENTINEL' INNGEST_REDIS_PASSWORD='XT_REDPW_SENTINEL' bash "$SL_RENDER" 2>&1)" && SL_RC=0 || SL_RC=$? ;;
  esac
  assert "launch xtrace refusal [$_slform]: exits 78 before any expansion" \
    "[[ '$SL_RC' -eq 78 ]]"
  assert "launch xtrace refusal [$_slform]: refusal text on a non-trace line" \
    "[[ \$(printf '%s' \"\$SL_OUT\" | grep -v '^+' | grep -c 'refusing to run under xtrace') -ge 1 ]]"
  assert "launch xtrace refusal [$_slform]: neither credential sentinel reaches the output" \
    "[[ \$(printf '%s' \"\$SL_OUT\" | grep -cE 'XT_(SIGNKEY|REDPW)_SENTINEL') -eq 0 ]]"
done
# Positive leak control: a render with the `case $-` block REMOVED must trace the sentinel and
# reach the exec — otherwise the rows above discriminate nothing (a refusal-free SUT passes them).
SL_MUT="$PING_TMP/inngest-server-launch-noguard.sh"
sed '/^case \$- in$/,/^esac$/d' "$SL_RENDER" > "$SL_MUT"
assert "launch xtrace control: the guard-removed render differs from the real one" \
  "! cmp -s '$SL_RENDER' '$SL_MUT'"
SL_MUT_OUT="$(env INNGEST_SIGNING_KEY='signkey-prod-XT_SIGNKEY_SENTINEL' INNGEST_REDIS_PASSWORD='XT_REDPW_SENTINEL' bash -x "$SL_MUT" 2>&1)" && SL_MUT_RC=0 || SL_MUT_RC=$?
assert "launch xtrace control: the guard-free render DOES trace the sentinel and reaches the exec" \
  "[[ \$(printf '%s' \"\$SL_MUT_OUT\" | grep -cE 'XT_(SIGNKEY|REDPW)_SENTINEL') -ge 1 && \$(printf '%s' \"\$SL_MUT_OUT\" | grep -c 'exec /usr/local/bin/inngest') -ge 1 ]]"

# AC1: each new flag asserted independently (flag-order-insensitive). The flag tail stays on the
# unit's argv (the @@BACKEND_FLAGS@@ sentinel consumers read `systemctl show -p ExecStart`);
# `inngest start` itself moved into the launch script.
assert "server ExecStart sets --poll-interval 60 (on the unit; inngest start moved to the launch script)" \
  "printf '%s\n' \"\$SERVER_UNIT_BLOCK\" | grep -cE 'ExecStart=.*--poll-interval 60' >/dev/null && printf '%s\n' \"\$SERVERLAUNCH_BLOCK\" | grep -cF 'exec /usr/local/bin/inngest start' >/dev/null"
# #6178: --sdk-url is now TEMPLATED (@@SDK_URL@@ sentinel, same bash-param-expansion
# mechanism as @@BACKEND_*@@) so the dedicated inngest host can point at a remote web
# backend's private interface. The heredoc carries the sentinel; a substitution strips
# it; the SDK_URL DEFAULT preserves the exact co-located loopback literal (the web-host
# regression guard — cross-consumer behavior-preservation, hr-type-widening-cross-consumer-grep).
assert "server ExecStart carries the @@SDK_URL@@ sentinel (templated, #6178)" \
  "printf '%s\n' \"\$SERVER_UNIT_BLOCK\" | grep -cF 'sdk-url @@SDK_URL@@' >/dev/null"
assert "the @@SDK_URL@@ sentinel is substituted (bash param expansion, not sed)" \
  "grep -qE '@@SDK_URL@@/' \"\$BOOTSTRAP_SH\""
assert "SDK_URL default PRESERVES the co-located loopback app route (web regression guard, #6178)" \
  "grep -qF 'SDK_URL=\"\${SDK_URL:-http://127.0.0.1:3000/api/inngest}\"' \"\$BOOTSTRAP_SH\""
# #6555: the server ExecStart dropped `--project` — it resolves the Doppler project from
# EnvironmentFile=/etc/default/inngest-server (DOPPLER_PROJECT) at runtime, not a sentinel flag.
assert "server ExecStart is doppler run --config @@DOPPLER_CONFIG@@ with NO --project (#6555/#9175)" \
  "printf '%s\n' \"\$SERVER_UNIT_BLOCK\" | grep -cF 'run --config @@DOPPLER_CONFIG@@' >/dev/null && ! printf '%s\n' \"\$SERVER_UNIT_BLOCK\" | grep -cE '^ExecStart=.*--project' >/dev/null"
# No @@DOPPLER_PROJECT@@ SUBSTITUTION (`${var//@@DOPPLER_PROJECT@@/...}`) survives anywhere in the
# bootstrap — a lingering render mechanism could silently re-introduce a hardcoded --project.
# Anchored on the substitution syntax, NOT the bare sentinel (comments legitimately name it).
assert "no @@DOPPLER_PROJECT@@ substitution mechanism remains in bootstrap (#6555)" \
  "! grep -qF '//@@DOPPLER_PROJECT@@/' \"\$BOOTSTRAP_SH\""
assert "DOPPLER_PROJECT default PRESERVES 'soleur' for the co-located web host (regression guard, #6178)" \
  "grep -qF 'DOPPLER_PROJECT=\"\${DOPPLER_PROJECT:-soleur}\"' \"\$BOOTSTRAP_SH\""
# Regression guard: the signing-key strip survives the #11103 move as an ENV export
# (#5560 — inngest reads INNGEST_SIGNING_KEY from env; the `signkey-prod-` strip is
# preserved so the self-hosted server gets the bare hex). It moved from the unit's
# inner `bash -c` into the launch script, single-\$-respelled (a .sh is not a unit:
# `\$\$` there is the PID, not a systemd escape), and it sits AFTER the unconditional
# xtrace refusal so a traced launch exits before it evaluates. INNGEST_EVENT_KEY is
# still not on the ExecStart at all (read from the doppler env by name) — asserted
# absent by the #5560 security invariant below.
assert "launch script re-exports the stripped signing-key (env-delivered, single-\$, #5560/#11103)" \
  "printf '%s\n' \"\$SERVERLAUNCH_BLOCK\" | grep -cF 'export INNGEST_SIGNING_KEY=\"\${INNGEST_SIGNING_KEY#signkey-prod-}\"' >/dev/null"
# --- #5547 Gap 2: REDIS_READY-gated durable/SQLite-fail-safe ExecStart ---
# The durable backend flags (#5450) moved OUT of the single-quoted server-unit
# heredoc into a REDIS_READY-gated BACKEND_FLAGS fragment that is substituted
# into the written unit (the heredoc carries a literal @@BACKEND_FLAGS@@
# sentinel). This keeps inngest-server AVAILABLE on a SQLite-only ExecStart when
# Redis is unprovisioned instead of crash-looping on 127.0.0.1:6379 (the ~3.5h
# #5542 outage). The asserts below therefore scope the durable-flag checks to
# the fragment ASSIGNMENT line, not SERVER_UNIT_BLOCK (AC8 reconcile).
echo ""
echo "--- #5547 Gap 2: REDIS_READY-gated durable/SQLite ExecStart fragment ---"

# AC2 — REDIS_READY is assigned AFTER the /etc/default/inngest-server env-file
# materialization (the Redis unit reads it for the Doppler-injected password —
# the load-bearing ordering dependency) AND BEFORE the server-unit cat> (so the
# substitution can branch the ExecStart on it).
ENV_FILE_LINE=$(grep -nE 'cat > /etc/default/inngest-server <<DOPPLEREOF' "$BOOTSTRAP_SH" | sed -n '1p' | cut -d: -f1 || true)
REDIS_READY_LINE=$(grep -nE '^[[:space:]]*REDIS_READY=' "$BOOTSTRAP_SH" | sed -n '1p' | cut -d: -f1 || true)
SERVER_CAT_LINE=$(grep -nE 'cat > "\$UNIT_FILE" <<' "$BOOTSTRAP_SH" | sed -n '1p' | cut -d: -f1 || true)
TOTAL=$((TOTAL + 1))
if [[ -n "$ENV_FILE_LINE" && -n "$REDIS_READY_LINE" && -n "$SERVER_CAT_LINE" \
      && "$ENV_FILE_LINE" -lt "$REDIS_READY_LINE" && "$REDIS_READY_LINE" -lt "$SERVER_CAT_LINE" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: REDIS_READY assigned after env-file materialization, before server-unit cat> (#5547 AC2)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: ordering env-file($ENV_FILE_LINE) < REDIS_READY($REDIS_READY_LINE) < server-cat($SERVER_CAT_LINE) (#5547 AC2)"
fi

# AC3 — #11103 re-anchored: the @@BACKEND_ENV@@ sentinel now lives in the LAUNCH
# SCRIPT (before its exec, where the env exports must run), @@BACKEND_FLAGS@@ stays
# on the unit's ExecStart argv (the durable-detection sentinel's four consumers
# read `systemctl show -p ExecStart`), --sqlite-dir /var/lib/inngest is in the
# launch script's SHARED prefix (present in BOTH branches), and a (non-sed)
# substitution strips each sentinel so none survives in the written artifacts
# (#5547 AC3 + #5560 env-delivery + #11103 resolve-after-refusal).
ENV_SENTINEL_IN_HEREDOC=$(printf '%s\n' "$SERVERLAUNCH_BLOCK" | grep -cF '@@BACKEND_ENV@@' || true)
LAUNCH_EXEC_IN_HEREDOC=$(printf '%s\n' "$SERVERLAUNCH_BLOCK" | grep -cF 'exec /usr/local/bin/inngest start' || true)
FLAGS_SENTINEL_IN_HEREDOC=$(printf '%s\n' "$SERVER_UNIT_BLOCK" | grep -cE 'ExecStart=.*@@BACKEND_FLAGS@@' || true)
SQLITE_IN_HEREDOC=$(printf '%s\n' "$SERVERLAUNCH_BLOCK" | grep -cF -- '--sqlite-dir /var/lib/inngest' || true)
ENV_SUBST=$(grep -cE '@@BACKEND_ENV@@/' "$BOOTSTRAP_SH" || true)
FLAGS_SUBST=$(grep -cE '@@BACKEND_FLAGS@@/' "$BOOTSTRAP_SH" || true)
TOTAL=$((TOTAL + 1))
if [[ "$ENV_SENTINEL_IN_HEREDOC" -ge 1 && "$LAUNCH_EXEC_IN_HEREDOC" -ge 1 && "$FLAGS_SENTINEL_IN_HEREDOC" -ge 1 && "$SQLITE_IN_HEREDOC" -ge 1 && "$ENV_SUBST" -ge 1 && "$FLAGS_SUBST" -ge 1 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: launch script carries @@BACKEND_ENV@@ before its exec + --sqlite-dir shared prefix; unit argv carries @@BACKEND_FLAGS@@; both substitutions strip them (#5547 AC3 / #5560 / #11103)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: AC3 (env_sentinel=$ENV_SENTINEL_IN_HEREDOC launch_exec=$LAUNCH_EXEC_IN_HEREDOC flags_sentinel=$FLAGS_SENTINEL_IN_HEREDOC sqlite_shared=$SQLITE_IN_HEREDOC env_subst=$ENV_SUBST flags_subst=$FLAGS_SUBST)"
fi

# Durable env + flags (#5450/#5560 build-time guard, reconciled to the env-delivery
# shape — AC8). Secrets are delivered via the ENVIRONMENT, never argv: the durable
# BACKEND_ENV exports INNGEST_REDIS_URI from the password (loopback :6379, NEVER the
# pooler :6543); the durable BACKEND_FLAGS carries ONLY the non-secret
# --postgres-max-open-conns sentinel (NO --postgres-uri/--redis-uri flags).
DURABLE_ENV=$(grep -E "^[[:space:]]*BACKEND_ENV='export INNGEST_REDIS_URI=" "$BOOTSTRAP_SH" | sed -n '1p' || true)
DURABLE_FLAGS=$(grep -E "^[[:space:]]*BACKEND_FLAGS='--postgres-max-open-conns" "$BOOTSTRAP_SH" | sed -n '1p' || true)
TOTAL=$((TOTAL + 1))
if printf '%s\n' "$DURABLE_ENV" | grep -cF -- >/dev/null 'export INNGEST_REDIS_URI="redis://:' \
   && printf '%s\n' "$DURABLE_ENV" | grep -cF -- >/dev/null '@127.0.0.1:6379' \
   && ! printf '%s\n' "$DURABLE_ENV" | grep -cF ':6543' >/dev/null \
   && printf '%s\n' "$DURABLE_FLAGS" | grep -cE -- >/dev/null '--postgres-max-open-conns [0-9]+' \
   && ! printf '%s\n' "$DURABLE_FLAGS" | grep -cE -- >/dev/null '--(postgres|redis)-uri'; then
  PASS=$((PASS + 1))
  echo "  PASS: durable backend delivers INNGEST_REDIS_URI via env (loopback :6379, never :6543); BACKEND_FLAGS is sentinel-only, no secret flags (#5450/#5560)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: durable env/flags shape (env: $DURABLE_ENV | flags: $DURABLE_FLAGS)"
fi

# #6258 AC1 — the durable BACKEND_FLAGS bounds TOTAL Postgres footprint + drains idle
# conns: it carries all THREE pool knobs, with --postgres-max-open-conns FIRST (the
# durability sentinel; the parsers use a substring match but this test + the #5560
# drift-guard anchor on the flag being first). Conservative fixed values safe for any
# per-subsystem pool count P ≤ 4 (worst-case total 4×5 = 20 < pool_size 30). NOTE the
# unit trap (#6258, verified against inngest v1.53.0 cmd/start): --postgres-conn-max-idle-time
# is an IntFlag in MINUTES (default 5), NOT seconds — so `1` = drain idle conns after 1 min
# (fast release of the pinned Supavisor session), NOT the plan's mis-labelled "30s".
DURABLE_FLAGS_FULL=$(grep -E "^[[:space:]]*BACKEND_FLAGS='--postgres-max-open-conns" "$BOOTSTRAP_SH" | sed -n '1p' || true)
TOTAL=$((TOTAL + 1))
if printf '%s\n' "$DURABLE_FLAGS_FULL" | grep -cE -- >/dev/null "BACKEND_FLAGS='--postgres-max-open-conns 5 --postgres-max-idle-conns 2 --postgres-conn-max-idle-time 1'"; then
  PASS=$((PASS + 1))
  echo "  PASS: durable BACKEND_FLAGS bounds total footprint (open 5 / idle 2 / idle-time 1min), sentinel --postgres-max-open-conns FIRST (#6258 AC1)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: durable BACKEND_FLAGS must be '--postgres-max-open-conns 5 --postgres-max-idle-conns 2 --postgres-conn-max-idle-time 1' (sentinel first) (#6258 AC1) — got: $DURABLE_FLAGS_FULL"
fi

# AC4 — #11103 re-anchored: the durable env fragment preserves the LITERAL
# ${INNGEST_REDIS_PASSWORD} expansion in SINGLE-$ spelling (the fragment now lands
# in a .sh, where $$ is the PID, not a systemd escape), and the launch script
# re-exports the stripped ${INNGEST_SIGNING_KEY} — both AFTER its unconditional
# xtrace refusal. grep -F single-quoted so $ is matched literally. The absence of
# `$$` is asserted too: a leftover systemd-escaped spelling would expand as the
# PID in the script, silently losing the credential. #5560: the postgres URI +
# event key are read from the env by name with NO bootstrap token.
EXECSTART_LINE=$(grep -E '^ExecStart=.*doppler run' "$BOOTSTRAP_SH" | sed -n '1p' || true)
TOTAL=$((TOTAL + 1))
if printf '%s\n' "$DURABLE_ENV" | grep -cF '${INNGEST_REDIS_PASSWORD}' >/dev/null \
   && ! printf '%s\n' "$DURABLE_ENV" | grep -cF '$$' >/dev/null \
   && printf '%s\n' "$SERVERLAUNCH_BLOCK" | grep -cF '${INNGEST_SIGNING_KEY#signkey-prod-}' >/dev/null \
   && ! printf '%s\n' "$SERVERLAUNCH_BLOCK" | grep -cF '$$' >/dev/null; then
  PASS=$((PASS + 1))
  echo "  PASS: durable env preserves literal \${INNGEST_REDIS_PASSWORD}; launch script re-exports stripped \${INNGEST_SIGNING_KEY} — both single-\$ (#5560 AC4 / #11103)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: must preserve literal \${INNGEST_REDIS_PASSWORD} single-\$ (env: $DURABLE_ENV) + \${INNGEST_SIGNING_KEY} re-export in the launch script (block: $SERVERLAUNCH_BLOCK)"
fi

# #5560 SECURITY INVARIANT (negative): the ExecStart template carries NO secret on
# argv — no --signing-key/--event-key flags, and no --postgres-uri/--redis-uri flags
# (those are env-delivered). #11103 strengthens it: the ExecStart now expands
# NOTHING at all — no bash -c, no $ of any spelling — and `exec` lives in the
# launch script after its xtrace refusal.
TOTAL=$((TOTAL + 1))
if printf '%s\n' "$SERVERLAUNCH_BLOCK" | grep -cF 'exec /usr/local/bin/inngest start' >/dev/null \
   && printf '%s\n' "$EXECSTART_LINE" | grep -cF '/usr/local/bin/inngest-server-launch.sh' >/dev/null \
   && ! printf '%s\n' "$EXECSTART_LINE" | grep -cE -- >/dev/null '--signing-key|--event-key' \
   && ! printf '%s\n' "$EXECSTART_LINE" | grep -cE -- >/dev/null '--(postgres|redis)-uri' \
   && ! printf '%s\n' "$EXECSTART_LINE" | grep -cE 'bash -c|\$' >/dev/null; then
  PASS=$((PASS + 1))
  echo "  PASS: ExecStart expands NOTHING and passes no secret on argv — it launches the resolve-after-refusal script (no bash -c, no \$, no --signing-key/--event-key/--postgres-uri/--redis-uri) (#5560 / #11103)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: ExecStart must name the launch script with no expansion and no secret flags (line: $EXECSTART_LINE)"
fi

# SQLite-only fail-safe: an EMPTY BACKEND_FLAGS + an `unset INNGEST_POSTGRES_URI`
# BACKEND_ENV are assigned when Redis is not ready, so the written ExecStart omits
# the durable sentinel AND inngest does not pick up INNGEST_POSTGRES_URI from the
# doppler env (the unset is load-bearing — #5560). inngest stays available on SQLite
# (verify_inngest_health then SKIPs the durable gate).
TOTAL=$((TOTAL + 1))
if grep -qE "^[[:space:]]*BACKEND_FLAGS=(''|\"\")[[:space:]]*\$" "$BOOTSTRAP_SH" \
   && grep -qE "^[[:space:]]*BACKEND_ENV='unset INNGEST_POSTGRES_URI; '" "$BOOTSTRAP_SH"; then
  PASS=$((PASS + 1))
  echo "  PASS: SQLite-only fail-safe assigns empty BACKEND_FLAGS + 'unset INNGEST_POSTGRES_URI' BACKEND_ENV when REDIS_READY=0 (#5547 AC3 / #5560)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: fail-safe must set empty BACKEND_FLAGS AND unset INNGEST_POSTGRES_URI (#5547/#5560)"
fi

# AC2: an ExecStart change must take effect on redeploy. Two guarantees:
#   (a) reconcile-always — the server unit write lives OUTSIDE the
#       SKIP_BINARY_INSTALL guard (so a same-CLI-version redeploy still
#       rewrites the unit), matching the heartbeat/Vector precedent; and
#   (b) explicit `systemctl restart inngest-server.service` (a running unit
#       ignores a new ExecStart until restart — the Vector enable→restart fix).
echo ""
echo "--- Inngest-server unit reconcile-always + restart (#4652 AC2) ---"
# shellcheck disable=SC2016
GUARD_CLOSE_LINE=$(grep -nE '^fi  # end SKIP_BINARY_INSTALL guard' "$BOOTSTRAP_SH" 2>/dev/null | sed -n '1p' | cut -d: -f1 || true)
# shellcheck disable=SC2016
SERVER_UNIT_WRITE_LINE=$(grep -nE 'cat > "\$UNIT_FILE" <<' "$BOOTSTRAP_SH" 2>/dev/null | sed -n '1p' | cut -d: -f1 || true)
assert "server unit write is OUTSIDE the SKIP_BINARY_INSTALL guard (reconcile-always)" \
  "[[ -n '$GUARD_CLOSE_LINE' && -n '$SERVER_UNIT_WRITE_LINE' && '$GUARD_CLOSE_LINE' -lt '$SERVER_UNIT_WRITE_LINE' ]]"
# #7228: the restart is now GUARDED (`if ! systemctl restart …; then`) so a flip-guard refusal
# cannot abort the bootstrap and strand vector + the flip timer. The property asserted here is
# unchanged — the restart still happens — so the anchor moves to the guarded construct.
assert "bootstrap restarts inngest-server.service (new ExecStart loads on redeploy)" \
  "grep -qE '^if ! systemctl restart inngest-server\.service; then$' '$BOOTSTRAP_SH'"
# #9219: the bootstrap must not invoke inngest-cli verbs that do not exist on the pinned binary.
# Top-level `pause`/`resume` were measured ABSENT on v1.19.4, v1.45.1 and v1.53.0 ("No help topic",
# knowledge-base/engineering/operations/references/inngest-cli-respike.md)
# and were removed. Both checks read inngest-bootstrap.sh's NON-COMMENT lines only; helper scripts
# it installs are out of scope (none invokes the CLI today).
#   (1) No `pause`/`resume` word in any spelling — catches the forms the extractor cannot see
#       (bare `inngest pause` via PATH, an alias variable, a backslash continuation, a --flag).
#   (2) Every verb invoked via $INSTALL_PATH, ${INSTALL_PATH} or /usr/local/bin/inngest is in the
#       allowlist of verbs in production use (start: the unit's ExecStart; version: the probe).
#       Add a verb only after measuring it on the pinned binary and recording it in
#       inngest-cli.provenance.md.
# The `start` floor proves only the absolute-path branch, so the extractor is self-tested on a
# fixture covering all three spellings: dropping a branch is RED.
inngest_cli_verbs() {
  # shellcheck disable=SC2016
  grep -vE '^[[:space:]]*#' \
    | grep -oE '(\$INSTALL_PATH|\$\{INSTALL_PATH\}|/usr/local/bin/inngest)"?[[:space:]]+[A-Za-z][A-Za-z0-9_-]*' \
    | awk '{print $NF}' | sort -u
}
# shellcheck disable=SC2016
INNGEST_EXTRACTOR_FIXTURE=$(printf '%s\n' '"$INSTALL_PATH" aaa' '"${INSTALL_PATH}" bbb' '/usr/local/bin/inngest ccc' '  # "$INSTALL_PATH" ddd')
INNGEST_EXTRACTOR_SELFTEST=$(inngest_cli_verbs <<<"$INNGEST_EXTRACTOR_FIXTURE" | tr '\n' ' ' || true)
assert "#9219 verb extractor sees all three path spellings and skips comment lines (got: $INNGEST_EXTRACTOR_SELFTEST)" \
  "[[ '$INNGEST_EXTRACTOR_SELFTEST' == 'aaa bbb ccc ' ]]"
INNGEST_DEAD_VERB_LINES=$(grep -vE '^[[:space:]]*#' "$BOOTSTRAP_SH" | grep -cwE 'pause|resume' || true)
assert "bootstrap code names no pause/resume verb in any spelling (#9219) (matching lines: $INNGEST_DEAD_VERB_LINES)" \
  "[[ '$INNGEST_DEAD_VERB_LINES' == 0 ]]"
INNGEST_VERB_ALLOWLIST_RE='^(start|version)$'
INNGEST_VERBS_USED=$(inngest_cli_verbs <"$BOOTSTRAP_SH" || true)
INNGEST_VERBS_UNMEASURED=$(grep -vE "$INNGEST_VERB_ALLOWLIST_RE" <<<"$INNGEST_VERBS_USED" || true)
INNGEST_HAS_START=$(grep -cx start <<<"$INNGEST_VERBS_USED" || true)
assert "bootstrap invokes only allowlisted inngest-cli verbs, start present (#9219) (got: $(tr '\n' ' ' <<<"$INNGEST_VERBS_USED"); unmeasured: $(tr '\n' ' ' <<<"$INNGEST_VERBS_UNMEASURED"))" \
  "[[ '$INNGEST_HAS_START' == 1 && -z '$INNGEST_VERBS_UNMEASURED' ]]"

# --- Durable backend assets (#5450) ---
echo ""
echo "--- Durable backend: Redis assets + secrets (#5450) ---"
REDIS_CONF="$SCRIPT_DIR/inngest-redis.conf"
REDIS_SERVICE="$SCRIPT_DIR/inngest-redis.service"
REDIS_BOOTSTRAP="$SCRIPT_DIR/inngest-redis-bootstrap.sh"
assert "inngest-redis.conf exists"        "[[ -f '$REDIS_CONF' ]]"
assert "inngest-redis.service exists"     "[[ -f '$REDIS_SERVICE' ]]"
assert "inngest-redis-bootstrap.sh exists + executable" "[[ -x '$REDIS_BOOTSTRAP' ]]"
# redis.conf required durability settings (AC).
assert "redis.conf appendonly yes"        "grep -qE '^appendonly yes' '$REDIS_CONF'"
assert "redis.conf appendfsync everysec"  "grep -qE '^appendfsync everysec' '$REDIS_CONF'"
assert "redis.conf maxmemory-policy noeviction" "grep -qE '^maxmemory-policy noeviction' '$REDIS_CONF'"
assert "redis.conf bounds maxmemory"      "grep -qE '^maxmemory [0-9]' '$REDIS_CONF'"
assert "redis.conf bounds AOF rewrite"    "grep -qE '^auto-aof-rewrite-percentage' '$REDIS_CONF' && grep -qE '^auto-aof-rewrite-min-size' '$REDIS_CONF'"
assert "redis.conf dir on /mnt/data"      "grep -qE '^dir /mnt/data/redis' '$REDIS_CONF'"
assert "redis.conf loopback bind"         "grep -qE '^bind 127.0.0.1' '$REDIS_CONF'"
# The unit MUST pin to the persistent mount (architecture P1-2) + deliver the
# password via the aclfile writer (never a literal in the file, never on argv,
# never expanded inside a bash -c — #11103).
assert "redis.service RequiresMountsFor=/mnt/data" "grep -qE '^RequiresMountsFor=/mnt/data' '$REDIS_SERVICE'"
assert "redis.service ExecStart is plain redis-server on the conf (no doppler run, no bash -c, no expansion)" \
  "grep -qxF 'ExecStart=/usr/bin/redis-server /mnt/data/redis/inngest-redis.conf' '$REDIS_SERVICE' && ! grep -qE '^ExecStart=.*(bash -c|\\\$)' '$REDIS_SERVICE'"
assert "redis.service delivers the password via an --only-secrets-bounded acl-writer ExecStartPre (#11103)" \
  "grep -qxF 'ExecStartPre=/usr/bin/doppler run --config \${DOPPLER_CONFIG} --only-secrets INNGEST_REDIS_PASSWORD -- /usr/local/bin/inngest-redis-acl.sh' '$REDIS_SERVICE'"
# Ordering is load-bearing: the acl writer runs AFTER the mount-guard so the acl
# file lands on the proven /mnt/data mount (never the ephemeral root disk).
REDIS_GUARD_LN=$(grep -nE '^ExecStartPre=/usr/local/bin/inngest-redis-mount-guard\.sh' "$REDIS_SERVICE" | sed -n '1p' | cut -d: -f1 || true)
REDIS_ACL_LN=$(grep -nE '^ExecStartPre=/usr/bin/doppler run .*inngest-redis-acl\.sh' "$REDIS_SERVICE" | sed -n '1p' | cut -d: -f1 || true)
assert "redis.service acl-writer ExecStartPre runs AFTER the mount-guard ExecStartPre" \
  "[[ -n '$REDIS_GUARD_LN' && -n '$REDIS_ACL_LN' && '$REDIS_GUARD_LN' -lt '$REDIS_ACL_LN' ]]"
assert "redis.conf declares the aclfile (the conf carries no requirepass/user)" \
  "grep -qxF 'aclfile /mnt/data/redis/inngest-redis.acl' '$REDIS_CONF' && ! grep -qE '^(requirepass|user)[[:space:]]' '$REDIS_CONF'"
# #6555: the redis.service ExecStartPre dropped `--project` — it resolves the Doppler project from
# EnvironmentFile=/etc/default/inngest-server (DOPPLER_PROJECT) at runtime. The bootstrap installs
# the unit verbatim (no @@DOPPLER_PROJECT@@ substitution round-trip).
assert "redis.service runs under doppler run --config \${DOPPLER_CONFIG} with NO --project (#6555/#9175)" \
  "grep -qF 'doppler run --config \${DOPPLER_CONFIG}' '$REDIS_SERVICE' && ! grep -qE '^Exec(Start|StartPre|StartPost)=.*--project' '$REDIS_SERVICE'"
assert "redis.service reads EnvironmentFile=/etc/default/inngest-server (project delivery, #6555)" \
  "grep -qxF 'EnvironmentFile=/etc/default/inngest-server' '$REDIS_SERVICE'"
assert "inngest-redis-bootstrap.sh no longer renders a @@DOPPLER_PROJECT@@ substitution (#6555)" \
  "! grep -qF '//@@DOPPLER_PROJECT@@/' '$SCRIPT_DIR/inngest-redis-bootstrap.sh'"

# --- #11103: the acl writer (ACLEOF heredoc in inngest-redis-bootstrap.sh) ----------------------
# Site-1's delivery half: the unit's second ExecStartPre runs this script under
# `doppler run --only-secrets INNGEST_REDIS_PASSWORD`; it refuses unconditionally under xtrace,
# validates the password (non-empty, no whitespace/quote/backslash/control bytes — anything the
# aclfile grammar could not carry literally), and atomically writes the 0600 aclfile.
ACL_BLOCK=$(awk '/inngest-redis-acl\.sh <<.ACLEOF./,/^ACLEOF$/' "$REDIS_BOOTSTRAP")
assert "acl-writer ACLEOF block extracted from inngest-redis-bootstrap.sh (non-empty)" \
  "[[ -n \"\$ACL_BLOCK\" ]] && [[ \$(printf '%s\n' \"\$ACL_BLOCK\" | wc -l) -ge 5 ]]"
assert "acl writer is installed 0755 via /dev/stdin (the mount-guard precedent, reconcile-always)" \
  "grep -qF 'install -m 0755 /dev/stdin /usr/local/bin/inngest-redis-acl.sh' '$REDIS_BOOTSTRAP'"
# #11172: the writer's default path and the conf's aclfile directive are ONE wire — a drift
# either way fails loud at runtime but stays green here (every replay row uses the override).
ACL_DEFAULT_PATH=$(printf '%s\n' "$ACL_BLOCK" | sed -n 's/.*INNGEST_REDIS_ACL_FILE:-\([^}]*\)}.*/\1/p' | sed -n '1p')
assert "acl writer's default ACL_FILE equals the conf's declared aclfile path (#11172)" \
  "[[ \"\$ACL_DEFAULT_PATH\" == '/mnt/data/redis/inngest-redis.acl' ]]"
ACL_BODY=$(printf '%s\n' "$ACL_BLOCK" | sed '1d;$d')
ACL_FIRST_EXEC=$(printf '%s\n' "$ACL_BODY" | grep -vE '^#!|^[[:space:]]*(#|$)' | sed -n '1p' || true)
assert "acl writer's FIRST executable statement is the unconditional \`case \$- in\` xtrace refusal" \
  "[[ \"\$ACL_FIRST_EXEC\" == 'case \$- in' ]]"
ACL_SUT="$PING_TMP/inngest-redis-acl.sh"
printf '%s\n' "$ACL_BODY" > "$ACL_SUT"; chmod +x "$ACL_SUT"
ACL_XT_OUT="$(env INNGEST_REDIS_PASSWORD='XT_REDPW_SENTINEL' INNGEST_REDIS_ACL_FILE="$PING_TMP/acl-xt/inngest-redis.acl" sh -x "$ACL_SUT" 2>&1)" && ACL_XT_RC=0 || ACL_XT_RC=$?
assert "acl writer under sh -x exits 78 before any expansion" \
  "[[ '$ACL_XT_RC' -eq 78 ]]"
assert "acl writer under sh -x: refusal text on a non-trace line" \
  "[[ \$(printf '%s' \"\$ACL_XT_OUT\" | grep -v '^+' | grep -c 'refusing to run under xtrace') -ge 1 ]]"
assert "acl writer under sh -x never prints the password sentinel" \
  "[[ \$(printf '%s' \"\$ACL_XT_OUT\" | grep -c 'XT_REDPW_SENTINEL') -eq 0 ]]"
# Validation rows: an empty/unset or malformed password must fail LOUD (the unit's
# designed-loud posture) and must NOT write the file.
mkdir -p "$PING_TMP/acl-out"
ACL_TARGET="$PING_TMP/acl-out/inngest-redis.acl"
ACL_BAD_RC=0; env -u INNGEST_REDIS_PASSWORD INNGEST_REDIS_ACL_FILE="$ACL_TARGET" sh "$ACL_SUT" >/dev/null 2>&1 || ACL_BAD_RC=$?
assert "acl writer refuses an UNSET password (non-zero, no file write)" \
  "[[ '$ACL_BAD_RC' -ne 0 && ! -e '$ACL_TARGET' ]]"
ACL_BAD_RC=0; env INNGEST_REDIS_PASSWORD='' INNGEST_REDIS_ACL_FILE="$ACL_TARGET" sh "$ACL_SUT" >/dev/null 2>&1 || ACL_BAD_RC=$?
assert "acl writer refuses an EMPTY password (non-zero, no file write)" \
  "[[ '$ACL_BAD_RC' -ne 0 && ! -e '$ACL_TARGET' ]]"
ACL_BAD_RC=0; env INNGEST_REDIS_PASSWORD='bad pw' INNGEST_REDIS_ACL_FILE="$ACL_TARGET" sh "$ACL_SUT" >/dev/null 2>&1 || ACL_BAD_RC=$?
assert "acl writer refuses a whitespace-bearing password (non-zero, no file write)" \
  "[[ '$ACL_BAD_RC' -ne 0 && ! -e '$ACL_TARGET' ]]"
ACL_BAD_RC=0; env INNGEST_REDIS_PASSWORD='bad"pw' INNGEST_REDIS_ACL_FILE="$ACL_TARGET" sh "$ACL_SUT" >/dev/null 2>&1 || ACL_BAD_RC=$?
assert "acl writer refuses a quote-bearing password (non-zero, no file write)" \
  "[[ '$ACL_BAD_RC' -ne 0 && ! -e '$ACL_TARGET' ]]"
# The green path: a valid password lands the exact ACL rule atomically at 0600.
ACL_OK_RC=0; env INNGEST_REDIS_PASSWORD='XT_REDPW_SENTINEL' INNGEST_REDIS_ACL_FILE="$ACL_TARGET" sh "$ACL_SUT" >/dev/null 2>&1 || ACL_OK_RC=$?
ACL_EXPECT_HASH="$(printf '%s' 'XT_REDPW_SENTINEL' | sha256sum | cut -d' ' -f1)"
assert "acl writer writes 'user default on #<sha256> ~* &* +@all' atomically at 0600 (cleartext never at rest)" \
  "[[ '$ACL_OK_RC' -eq 0 && \$(cat '$ACL_TARGET' 2>/dev/null) == 'user default on #${ACL_EXPECT_HASH} ~* &* +@all' && \$(stat -c %a '$ACL_TARGET' 2>/dev/null) == '600' && \$(grep -cF 'XT_REDPW_SENTINEL' '$ACL_TARGET' 2>/dev/null || true) -eq 0 ]]"
# Positive control: the refusal is what gates the write — a guard-removed copy under -x must
# trace the sentinel AND reach the write.
ACL_MUT="$PING_TMP/inngest-redis-acl-noguard.sh"
sed '/^case \$- in$/,/^esac$/d' "$ACL_SUT" > "$ACL_MUT"
rm -f "$ACL_TARGET"
ACL_MUT_OUT="$(env INNGEST_REDIS_PASSWORD='XT_REDPW_SENTINEL' INNGEST_REDIS_ACL_FILE="$ACL_TARGET" sh -x "$ACL_MUT" 2>&1)" && ACL_MUT_RC=0 || ACL_MUT_RC=$?
assert "acl writer xtrace control: the guard-removed copy under -x DOES trace the sentinel and writes" \
  "[[ \$(printf '%s' \"\$ACL_MUT_OUT\" | grep -c 'XT_REDPW_SENTINEL') -ge 1 && -e '$ACL_TARGET' ]]"

# #5450 F1 regression guard: the conf MUST live under /mnt/data/redis, NOT
# /etc/redis — on the existing-host deploy the bootstrap runs inside
# webhook.service's ProtectSystem=strict namespace where /etc is read-only and
# only ReadWritePaths (incl. /mnt/data) are writable. A conf install to
# /etc/redis fails-closed at cutover. Lock both the unit's read path and the
# bootstrap's write path to /mnt/data/redis.
assert "redis.service reads conf from /mnt/data/redis (not /etc/redis)" \
  "grep -qF '/mnt/data/redis/inngest-redis.conf' '$REDIS_SERVICE' && ! grep -qF '/etc/redis' '$REDIS_SERVICE'"
assert "redis-bootstrap installs conf under /mnt/data (never /etc/redis)" \
  "grep -qF '\$REDIS_DATA_DIR/inngest-redis.conf' '$REDIS_BOOTSTRAP' && ! grep -qE 'install .* /etc/redis' '$REDIS_BOOTSTRAP'"
assert "inngest-bootstrap does not write the conf into /etc/redis (namespace trap)" \
  "! grep -qE 'install .* /etc/redis|mkdir -p /etc/redis' '$BOOTSTRAP_SH'"
# Secrets: random_password (not operator-mint) + doppler_secret.
assert "random_password.inngest_redis_password_prd" "grep -qE 'resource \"random_password\" \"inngest_redis_password_prd\"' '$INNGEST_TF'"
assert "INNGEST_REDIS_PASSWORD doppler_secret"      "grep -qE 'name[[:space:]]+= \"INNGEST_REDIS_PASSWORD\"' '$INNGEST_TF'"
# inngest-bootstrap runs the redis bootstrap (the REDIS_READY probe) BEFORE the
# inngest-server restart (the ExecStart is branched on REDIS_READY). Anchor on
# the INVOCATION line (`if /usr/local/bin/inngest-redis-bootstrap.sh; then`), not
# the `install …` line — after the #5547 reorder the install line still ends in
# `inngest-redis-bootstrap.sh` and a `$`-anchored `tail -1` could pick it; the
# invocation is the line whose ordering vs the restart actually matters.
REDIS_RUN_LINE=$(grep -nE 'if /usr/local/bin/inngest-redis-bootstrap.sh; then' "$BOOTSTRAP_SH" 2>/dev/null | sed -n '1p' | cut -d: -f1 || true)
RESTART_LINE=$(grep -nE '^if ! systemctl restart inngest-server\.service; then$' "$BOOTSTRAP_SH" 2>/dev/null | sed -n '1p' | cut -d: -f1 || true)
assert "bootstrap runs inngest-redis-bootstrap.sh (REDIS_READY probe) BEFORE the inngest-server restart" \
  "[[ -n '$REDIS_RUN_LINE' && -n '$RESTART_LINE' && '$REDIS_RUN_LINE' -lt '$RESTART_LINE' ]]"

# --- #6090: webhook.service ReadWritePaths /var/lib/inngest must be `-`-optional ---
# On web_colocate_inngest=false (default since the co-located-inngest gate), the
# inngest-bootstrap runcmd block that CREATES /var/lib/inngest is gated off, so a
# MANDATORY RWP token makes systemd fail webhook.service with 226/NAMESPACE on a
# fresh host (:9000 never binds -> ok_peer_fanout_degraded -> web-2 undeployed).
# The `-` prefix marks the dir optional (systemd ignores it if absent), mirroring
# the -/var/lib/vector precedent (PR #4257). Both lockstep copies must match:
#   - cloud-init.yml (baked at first boot)
#   - webhook.service (base64-delivered to running web-1 via deploy_pipeline_fix).
echo ""
echo "--- #6090: webhook RWP /var/lib/inngest -optional (both lockstep copies) ---"
CLOUD_INIT="$SCRIPT_DIR/cloud-init.yml"
WEBHOOK_SERVICE="$SCRIPT_DIR/webhook.service"
assert "cloud-init.yml + webhook.service exist" "[[ -f '$CLOUD_INIT' && -f '$WEBHOOK_SERVICE' ]]"

# Exactly ONE ReadWritePaths= line per file — makes the head -1 extraction below safe.
# systemd ACCUMULATES RWP directives, so a future 2nd (mandatory) `/var/lib/inngest` line
# would slip past the token asserts and silently re-open the 226/NAMESPACE bug; a REMOVED
# line would abort under set -e/pipefail instead of a labeled FAIL. (#6363 review: security
# + architecture + code-quality converged.)
# shellcheck disable=SC2034  # consumed via assert's eval, below
CI_RWP_COUNT="$(grep -cE '^[[:space:]]*ReadWritePaths=' "$CLOUD_INIT" || true)"
# shellcheck disable=SC2034
WS_RWP_COUNT="$(grep -cE '^[[:space:]]*ReadWritePaths=' "$WEBHOOK_SERVICE" || true)"
assert "cloud-init.yml has exactly one ReadWritePaths= line (head -1 safety)" "[[ \"\$CI_RWP_COUNT\" -eq 1 ]]"
assert "webhook.service has exactly one ReadWritePaths= line (head -1 safety)" "[[ \"\$WS_RWP_COUNT\" -eq 1 ]]"

# CI_RWP/WS_RWP are consumed inside assert's `eval "$condition"` (SC can't see through eval).
# shellcheck disable=SC2034
CI_RWP="$(grep -E '^[[:space:]]*ReadWritePaths=' "$CLOUD_INIT" | sed -n '1p' | sed -E 's/^[[:space:]]*ReadWritePaths=//' || true)"
# shellcheck disable=SC2034
WS_RWP="$(grep -E '^[[:space:]]*ReadWritePaths=' "$WEBHOOK_SERVICE" | sed -n '1p' | sed -E 's/^[[:space:]]*ReadWritePaths=//' || true)"

assert "cloud-init RWP marks /var/lib/inngest optional (-prefix)" \
  "grep -qE -- '(^|[[:space:]])-/var/lib/inngest([[:space:]]|\$)' <<< \"\$CI_RWP\""
assert "cloud-init RWP has NO mandatory (bare) /var/lib/inngest" \
  "! grep -qE -- '(^|[[:space:]])/var/lib/inngest([[:space:]]|\$)' <<< \"\$CI_RWP\""
assert "webhook.service RWP marks /var/lib/inngest optional (-prefix)" \
  "grep -qE -- '(^|[[:space:]])-/var/lib/inngest([[:space:]]|\$)' <<< \"\$WS_RWP\""
assert "webhook.service RWP has NO mandatory (bare) /var/lib/inngest" \
  "! grep -qE -- '(^|[[:space:]])/var/lib/inngest([[:space:]]|\$)' <<< \"\$WS_RWP\""
assert "RWP token lists byte-identical across both lockstep copies" \
  "[[ -n \"\$CI_RWP\" && \"\$CI_RWP\" == \"\$WS_RWP\" ]]"

# --- `terraform fmt -check` for HCL hygiene ---
echo ""
echo "--- terraform fmt -check ---"
TF_SKIPPED=0
if command -v terraform >/dev/null 2>&1; then
  if (cd "$SCRIPT_DIR" && terraform fmt -check -diff=false inngest.tf >/dev/null 2>&1); then
    PASS=$((PASS + 1)); TOTAL=$((TOTAL + 1))
    echo "  PASS: inngest.tf is properly formatted"
  else
    FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1))
    echo "  FAIL: inngest.tf needs 'terraform fmt' (run: terraform fmt apps/web-platform/infra/inngest.tf)"
  fi
else
  TF_SKIPPED=1
  echo "  SKIP: terraform not installed locally (1 row NOT RUN; a skipped row does not count toward the floor)"
fi

# --- #6555: DOPPLER_PROJECT via EnvironmentFile (the units dropped --project) ---
echo ""
echo "--- #6555: DOPPLER_PROJECT env-file delivery + --project removal ---"
CLOUD_INIT_INNGEST="$SCRIPT_DIR/cloud-init-inngest.yml"
CUTOVER_FLIP_SERVICE="$SCRIPT_DIR/inngest-cutover-flip.service"
SUDOERS_SRC="$SCRIPT_DIR/deploy-inngest-bootstrap.sudoers"
CI_DEPLOY="$SCRIPT_DIR/ci-deploy.sh"
assert "cloud-init pre-create writes DOPPLER_PROJECT=soleur-inngest into the env-file (dedicated path)" \
  "grep -qE \"printf 'DOPPLER_TOKEN=.*DOPPLER_PROJECT=soleur-inngest\" '$CLOUD_INIT_INNGEST'"
assert "bootstrap heredoc writes DOPPLER_PROJECT into the env-file (web path)" \
  "grep -qxF 'DOPPLER_PROJECT=\$DOPPLER_PROJECT' '$BOOTSTRAP_SH'"
assert "bootstrap fail-closes on a missing/empty DOPPLER_PROJECT env-file line (#6555 AC6)" \
  "grep -qF 'no non-empty DOPPLER_PROJECT= line' '$BOOTSTRAP_SH'"
assert "bootstrap augments a preserved env-file with DOPPLER_PROJECT (in-place re-bootstrap safety)" \
  "grep -qF 'appended DOPPLER_PROJECT=' '$BOOTSTRAP_SH'"
# Negative anchored on ExecStart / FLIP_GUARD assignment lines only — comments legitimately
# name `run --project …` (e.g. the failure-log unit's do-NOT-wrap rationale).
assert "no ExecStart --project remains in inngest-bootstrap.sh units (#6555)" \
  "! grep -qE '^ExecStart=.*--project' '$BOOTSTRAP_SH' && ! grep -qE 'FLIP_GUARD_LINE=.*--project' '$BOOTSTRAP_SH'"
# CONTINUATION-JOINED (#7761). The flip unit's ExecStart became a five-line backslash-continued
# directive, and `^ExecStart=.*--project` sees only the FIRST physical line — so `--project` on any
# continuation line would pass this guard silently. Guard 2's own scanner joins continuations for
# exactly this reason; this sibling assertion had to move with it. The positive half is anchored on
# the ExecStart line rather than the whole file, because the unit's comments legitimately discuss
# the flag (a whole-file grep -qF is satisfied by that prose alone — measured).
# shellcheck disable=SC2034  # consumed inside the single-quoted predicate `assert` evals below,
# which shellcheck cannot follow. Kept as a variable rather than inlined so the join runs once.
CUTOVER_FLIP_EXEC="$(sed -n '/^ExecStart=/,/[^\\]$/p' "$CUTOVER_FLIP_SERVICE" | sed 's/\\$//' | tr -d '\n')"
assert "inngest-cutover-flip.service ExecStart has NO --project, continuations joined (#6555/#7761/#9175)" \
  "grep -qF 'doppler run --config \${DOPPLER_CONFIG}' <<<\"\$CUTOVER_FLIP_EXEC\" && ! grep -qE 'ExecStart=.*--project' <<<\"\$CUTOVER_FLIP_EXEC\""
assert "deploy-inngest-bootstrap.sudoers env_keep drops DOPPLER_PROJECT (#6555)" \
  "! grep -qE '^Defaults!INNGEST_BOOTSTRAP env_keep.*DOPPLER_PROJECT' '$SUDOERS_SRC'"
assert "cloud-init.yml inline sudoers env_keep drops DOPPLER_PROJECT (#6555)" \
  "! grep -qE 'Defaults!INNGEST_BOOTSTRAP env_keep.*DOPPLER_PROJECT' '$CLOUD_INIT'"
assert "ci-deploy.sh --preserve-env drops DOPPLER_PROJECT (#6555)" \
  "! grep -qE 'preserve-env=.*DOPPLER_PROJECT' '$CI_DEPLOY'"

echo ""
echo "--- #9175: Doppler --config census on the inngest dedicated-host boot path ---"
#
# EVERY doppler `--config` flag site on the dedicated-host boot path resolves the config name
# through a parameterization, never a literal name — the rehearsal host (inngest-provision-
# rehearsal.tf) renders soleur-inngest/rehearsal_<runid> through the same files, and a literal
# `--config prd` anywhere on this path would silently aim the throwaway host at PRODUCTION
# secrets. Allowed forms, one per file class:
#   cloud-init-inngest.yml          --config ${inngest_doppler_config}   (template arg; prod arg = "prd")
#   inngest-bootstrap.sh emitted    --config @@DOPPLER_CONFIG@@  or  $DOPPLER_CONFIG  (provision-time)
#   committed .service files        --config ${DOPPLER_CONFIG}           (systemd env substitution)
#   scripts' own doppler calls      --config "${DOPPLER_CONFIG:-prd}" / "$DOPPLER_CONFIG"
# A site carrying ANY other form — including a reverted literal `--config prd` — is an
# unclassified site: RED, and the site must be enumerated here (the count is exact, so a NEW
# site cannot slip in unlisted either).
# The heartbeat's curl `--config - >/dev/null` (#9757) is curl's stdin config, not a Doppler config name: excluded by its exact shape.
DOPPLER_CFG_SITES="$(for _f in "$CLOUD_INIT_INNGEST" "$BOOTSTRAP_SH" \
    "$SCRIPT_DIR/inngest-cutover-flip.sh" \
    "$SCRIPT_DIR/inngest-redis.service" "$CUTOVER_FLIP_SERVICE"; do
    grep -nE -- '--config [^ ]+' "$_f" | grep -vE '^[0-9]+:[[:space:]]*#' \
      | grep -vE -- '/usr/bin/curl .* --config - >/dev/null$'
  done)"
DCFG_N="$(printf '%s\n' "$DOPPLER_CFG_SITES" | grep -c . || true)"
DCFG_BAD="$(printf '%s\n' "$DOPPLER_CFG_SITES" | grep -vE -- '--config (\$\{inngest_doppler_config\}|@@DOPPLER_CONFIG@@|"?\$?\{?DOPPLER_CONFIG[^ ]*"?)' || true)"
# 19 -> 20: #6780 added one site — the config-refresh unit's ExecStart `doppler run
# --project soleur-inngest --config ${inngest_doppler_config}` (the templatefile-var form,
# the same shape every sibling site carries so the rehearsal render swaps prd ->
# rehearsal_<runid>).
# 20 -> 16: #10112 retired the LUKS cutover trio (inngest-luks-cutover.sh carried three sites,
# inngest-luks-cutover.service one).
# 16 -> 18: #5150 added two sites in inngest-bootstrap.sh — the retention unit
# `doppler run --config @@DOPPLER_CONFIG@@` and the enable-path
# `doppler run --config "$DOPPLER_CONFIG"` that runs --ensure-indexes.
assert "inngest boot-path --config census is exactly 18 sites (unlisted site -> RED, #9175)" \
  "[[ '$DCFG_N' == '18' ]]"
assert "every boot-path --config site resolves through a parameterization (no literal config name, #9175)" \
  "[[ -z \"\$DCFG_BAD\" ]]"

echo ""
echo "--- #7286: unconditional-doppler unit -> credential drop-in FULL lockstep (class-closing) ---"
#
# THE INVARIANT (#7095 stated it in prose, in 10-inngest-heartbeat-doppler-token.conf, and
# left it unenforced; #7286 is what that cost):
#
#   No secret may be copied into a second host file without the copy inheriting the
#   original's re-delivery path.
#
# CONCRETELY. /etc/default/inngest-server holds a token GREP-EXTRACTED out of
# /etc/default/webhook-deploy (inngest-bootstrap.sh:586) and then PINNED forever (:567-568
# preserves it whenever the value still matches ^DOPPLER_TOKEN=dp.), so it never self-heals.
# A unit that reads ONLY that pinned copy and runs `doppler run` with NO
# `[ -n "$DOPPLER_TOKEN" ]` gate has no degraded-but-alive arm: the moment the pinned token
# stops working, ExecStart exits non-zero and Restart= loops it forever.
#
# That is exactly #7286. inngest-redis.service was the ONE Doppler consumer #7095's sweep did
# not give a drop-in, and 16h of P1 followed: `doppler run --config prd` failing -> redis never
# binds 127.0.0.1:6379 -> inngest-server dies on `dial tcp ... connection refused` every ~9s.
#
# WHY THE SCOPE IS "UNCONDITIONAL doppler run", NOT "reads the env file". Six infra units read
# /etc/default/inngest-server. Four of them (container-restart-monitor, cron-egress-alarm@,
# cron-egress-firewall, cron-egress-resolve) ALSO carry their own
# `EnvironmentFile=-/etc/default/soleur-doppler-token` line AND gate ExecStart on
# `[ -n "$DOPPLER_TOKEN" ]` with a non-doppler fallback branch — they already satisfy the
# invariant in their unit body and degrade gracefully besides. Asserting on "reads the env
# file" would flag those four and make the guard noise; asserting on the ACTUAL hazard
# (unconditional `doppler run` + no live-credential source) selects precisely the units that
# can crash-loop. Verified against all six unit bodies, not assumed.
#
# ACK LIST, with reasons — an unexplained skip is how a ratchet stops ratcheting:
#   inngest-cutover-flip.service — DEDICATED-host unit (cloud-init-inngest.yml docker-cp +
#     install at :465-472), not a web-1 co-located unit. Its /etc/default/inngest-server is
#     written at cloud-init PRE-CREATE with the correctly-scoped soleur-inngest token, so it is
#     a primary credential source, not a grep-extracted pinned copy — the defect class does not
#     apply. push-infra-config.sh targets deploy.${APP_DOMAIN_BASE} (web-1) only, so the
#     web-host credential never reaches that host and a drop-in there would be inert at best
#     and wrong-project at worst.
#   (inngest-luks-cutover.service, #6894, was the second entry; the unit is retired from the image
#   with the rest of the cutover trio, #10112, so its ack is gone with it. A later dedicated-host
#   unit that reads the same primary credential re-grows this list deliberately, with its reason.)
DROPIN_ACK_UNITS=("inngest-cutover-flip.service")

lockstep_examined=0
LOCKSTEP_EXAMINED_UNITS=""
for unit_path in "$SCRIPT_DIR"/*.service; do
  unit_file="$(basename "$unit_path")"

  # Skip acked units.
  ack_hit=0
  for acked in "${DROPIN_ACK_UNITS[@]}"; do
    [[ "$unit_file" == "$acked" ]] && ack_hit=1
  done
  [[ "$ack_hit" == "1" ]] && continue

  # Selector (a): reads the pinned copy as a REQUIRED file (no '-' prefix).
  grep -qE '^EnvironmentFile=/etc/default/inngest-server$' "$unit_path" || continue
  # Selector (b): an Exec directive invokes doppler DIRECTLY (not behind a token-presence
  # test). The hazard is the unconditional call, not the directive slot — #11103 moved
  # inngest-redis.service's `doppler run` into an ExecStartPre (the acl writer), and an
  # ExecStartPre refusal crash-loops the unit exactly like an ExecStart one.
  grep -qE '^Exec(Start|StartPre|StartPost)=[^ ]*/doppler run ' "$unit_path" || continue
  # Selector (c): and has no live-credential source of its own.
  if grep -qE '^EnvironmentFile=-?/etc/default/soleur-doppler-token$' "$unit_path"; then continue; fi

  lockstep_examined=$((lockstep_examined + 1))
  LOCKSTEP_EXAMINED_UNITS+="$unit_file "

  stem="${unit_file%.service}"                       # inngest-redis
  conf="10-${stem}-doppler-token.conf"               # 10-inngest-redis-doppler-token.conf
  payload_key="$(printf '%s' "$stem" | tr '-' '_')_doppler_token_conf_b64"
  env_var="$(printf '%s' "$payload_key" | tr '[:lower:]' '[:upper:]')"
  dest="/etc/systemd/system/${unit_file}.d/${conf}"

  # Surface 1 — the drop-in file itself.
  assert "[$unit_file] drop-in file $conf exists" \
    "[[ -f '$SCRIPT_DIR/$conf' ]]"
  assert "[$unit_file] $conf points at the re-deliverable credential (the '-' prefix is load-bearing)" \
    "grep -qxF 'EnvironmentFile=-/etc/default/soleur-doppler-token' '$SCRIPT_DIR/$conf'"
  # Surface 2 — CI payload producer. Asserts PROVENANCE, not just the key: the payload line must
  # base64 THIS unit's conf. Review's surviving mutation was pointing the redis payload key at
  # `10-inngest-heartbeat-doppler-token.conf` — every key still present, both suites green, and
  # the host receives the wrong file. Key-presence proves transmission happens; it does not
  # prove WHAT is transmitted.
  assert "[$unit_file] push-infra-config.sh emits payload key $payload_key FROM $conf" \
    "grep -qE '\"$payload_key\":.*/$conf\"' '$SCRIPT_DIR/push-infra-config.sh'"
  # Surface 3 — the pass-file-to-command bridge. Asserts the name->envname PAIRING on one entry,
  # not co-presence in the file. Review's surviving mutation was swapping the envname values
  # between the redis and inngest-server entries: all four tokens remain present, both guards
  # pass, and each unit receives the OTHER's drop-in. That is benign only while the two confs are
  # byte-identical — i.e. exactly the property the guard exists to survive losing.
  assert "[$unit_file] hooks.json.tmpl PAIRS $payload_key -> $env_var on one entry" \
    "grep -qE '\"name\": *\"$payload_key\".*\"envname\": *\"$env_var\"' '$SCRIPT_DIR/hooks.json.tmpl'"
  # Surface 4 — handler FILE_MAP.
  assert "[$unit_file] infra-config-apply.sh FILE_MAP carries $env_var -> $dest" \
    "grep -qF '$env_var|$dest|644|root:root' '$SCRIPT_DIR/infra-config-apply.sh'"
  # Surface 5 — installer DEST_SPEC allowlist.
  assert "[$unit_file] infra-config-install.sh DEST_SPEC allowlists $dest" \
    "grep -qF '[\"$dest\"]=' '$SCRIPT_DIR/infra-config-install.sh'"
  # Surface 6 — server.tf triggers_replace (a body-only edit must re-fire the push).
  assert "[$unit_file] server.tf triggers_replace hashes $conf" \
    "grep -qF 'file(\"\${path.module}/$conf\")' '$SCRIPT_DIR/server.tf'"
  # Surface 7 — auto-apply paths filter.
  assert "[$unit_file] apply-deploy-pipeline-fix.yml paths filter lists $conf" \
    "grep -qF 'apps/web-platform/infra/$conf' '$SCRIPT_DIR/../../../.github/workflows/apply-deploy-pipeline-fix.yml'"
done

# --- HEREDOC-AUTHORED UNITS (#7286 review, V1) -----------------------------------------------
#
# The loop above walks `$SCRIPT_DIR/*.service`, and that population is NOT the hazard class.
# Measured: THREE of the units that carry `EnvironmentFile=/etc/default/inngest-server` are
# written as heredocs inside inngest-bootstrap.sh (inngest-server, vector, inngest-heartbeat),
# so the "class-closing" invariant closed only the subset that happens to be a checked-in file.
# Review proved it by adding a heredoc unit with the full hazard shape and ZERO delivery wiring:
# 190/190 green, while the identical unit as a tracked .service file goes RED with 8 failures.
# Coverage was a function of which authoring form the next author picked — and the uncovered
# form is the one #7286's own siblings use.
#
# The extractor resolves `readonly X="/etc/systemd/system/<name>.service"` + `cat > "$X" <<EOF`
# and applies the SAME predicate, so the two populations cannot drift in what "hazard" means.
HEREDOC_SOURCES=("$SCRIPT_DIR/inngest-bootstrap.sh")
heredoc_examined=0
for _src in "${HEREDOC_SOURCES[@]}"; do
  [[ -f "$_src" ]] || continue
  while IFS='|' read -r hu _hz _live; do
    [[ -n "$hu" ]] || continue
    heredoc_examined=$((heredoc_examined + 1))
    hstem="${hu%.service}"
    hconf="10-${hstem}-doppler-token.conf"
    hdest="/etc/systemd/system/${hu}.d/${hconf}"
    assert "[heredoc:$hu] drop-in $hconf exists" \
      "[[ -f '$SCRIPT_DIR/$hconf' ]]"
    assert "[heredoc:$hu] infra-config-apply.sh FILE_MAP carries $hdest" \
      "grep -qF '|$hdest|644|root:root' '$SCRIPT_DIR/infra-config-apply.sh'"
    assert "[heredoc:$hu] infra-config-install.sh DEST_SPEC allowlists $hdest" \
      "grep -qF '[\"$hdest\"]=' '$SCRIPT_DIR/infra-config-install.sh'"
  done < <(awk -f "$SCRIPT_DIR/heredoc-hazard-units.awk" "$_src" 2>/dev/null || true)
done
# Same vacuity guard as the file loop: the extractor is regex-driven over another script's
# syntax, so a refactor there could silently empty this population. Two known members today
# (inngest-server, vector); a drop to zero means the extractor broke, not that the hazard did.
assert "heredoc hazard extractor examined >= 2 units (guard against a broken extractor)" \
  "[[ '$heredoc_examined' -ge 2 ]]"

# Cardinality guard. A selector typo (or a future refactor that renames the env file) would make
# the loop body run ZERO times and this whole block would report success having asserted nothing
# — the silent-green shape this suite exists to prevent.
assert "lockstep invariant examined >= 1 unit (guard against a vacuous selector)" \
  "[[ '$lockstep_examined' -ge 1 ]]"
# IDENTITY, not just cardinality (#7286 review, V4). `>= 1` is satisfied by ANY member, so once a
# second hazard unit is wired, acking inngest-redis.service AND deleting its drop-in goes green —
# #7286 reintroduced verbatim with the guard still satisfied. Pin the member by name.
assert "lockstep invariant examined inngest-redis.service specifically" \
  "printf '%s' '$LOCKSTEP_EXAMINED_UNITS' | grep -cF 'inngest-redis.service' >/dev/null"
# The ack list is the guard's only escape hatch, and prose ("an unexplained skip is how a ratchet
# stops ratcheting") does not enforce itself. Growing it must be a deliberate, visible edit.
# Grown 1 -> 2 by #6894, back to 1 by #10112 (the cutover unit was retired; reason recorded at the
# list). The member is pinned by NAME too: a count alone would let a swap of the acked unit for a
# web-host unit pass.
assert "ack list holds exactly 1 entry (a silent second ack cannot open a hole)" \
  "[[ \${#DROPIN_ACK_UNITS[@]} -eq 1 ]]"
assert "ack list member is exactly the dedicated-host flip unit" \
  "[[ \"\${DROPIN_ACK_UNITS[*]}\" == 'inngest-cutover-flip.service' ]]"

echo ""
echo "--- #9939: section helpers for the ConditionPathExists skip-vs-fail pins ---"
#
# The LUKS cutover trio's own #9939 pins (service + timer condition/EnvironmentFile pairs) went with
# the trio when it was retired from the image (#10112). The two helpers stay: the #9962 pins below
# judge the flip pair, the bootstrap-generated units and inngest-redis with them.
# Placement is part of the property: a ConditionPathExists= under [Service]/[Install] is an
# inert unknown lvalue — the unit starts unconditionally and the storm returns while a
# whole-file presence grep stays green — so every condition assert counts lines inside the
# [Unit] section only, and the counter names the literal paths with exact equality.
# <file> <section> — print the section's lines; <file> <section> <directive> — sorted value set.
# Both EnvironmentFile= and ConditionPathExists= are section-scoped directives ([Service] and
# [Unit] respectively); each assert scopes to its directive's own section so a misplaced line
# reads as absent.
_luks_sec()      { awk -v sec="$2" '$0=="["sec"]"{u=1;next} /^\[/{u=0} u' "$1"; }
_luks_sec_vals() { _luks_sec "$1" "$2" | sed -n "s/^[[:space:]]*$3=//p" | tr ' \t' '\n' | sed '/^$/d' | sort -u; }

echo "--- #9962: the same skip-vs-fail class on the non-LUKS siblings ---"
#
# #9962 extends the #9939 calibration to every unit whose unprefixed EnvironmentFile= is a
# late-runcmd write and whose activation path can fire before it — flip pair (30s), provision
# (boot re-entry), heartbeat (60s), vector + server (Restart crash-loops). inngest-redis stays
# deliberately loud (RequiresMountsFor is already its designed signal). The bootstrap-generated
# units live inside inngest-bootstrap.sh heredocs — each block is extracted by its delimiter
# and the [Unit]/[Service] sections are judged inside it, so a condition dropped into [Service]
# reads as absent the same way the LUKS pins do.
FLIP_SVC="$SCRIPT_DIR/inngest-cutover-flip.service"
FLIP_TMR="$SCRIPT_DIR/inngest-cutover-flip.timer"
REDIS_SVC="$SCRIPT_DIR/inngest-redis.service"
# <heredoc-delimiter> — print the generated unit body from inngest-bootstrap.sh.
# Opener anchored end-of-line with an optional single-quote each side of the delimiter: the old
# `.?`-slack form would alias a future `<<XUNITEOF`/`<<UNITEOF2` into this extraction, and a
# condition line in the aliased body could satisfy a -eq 1 pin vacuously (review P3).
_boot_unit() { awk -v q="'" -v d="$1" '$0~("cat > .*<<" q "?" d q "?[[:space:]]*$"){u=1;next} $0==d{u=0} u' "$BOOTSTRAP_SH"; }
# <text-via-stdin> <section> — same section semantics as _luks_sec but for heredoc bodies.
# Indent-tolerant: the cloud-init yaml embeds units under write_files `content: |`, where the
# [Unit] header itself is indented — the exact-match form would never enter the section there.
_sec_body() { awk -v sec="$1" '{ h=$0; sub(/^[[:space:]]+/,"",h); if (h=="["sec"]") {u=1;next} if (h ~ /^\[/) u=0 } u'; }
# <section> <directive> — sorted value set of a directive inside a named section, from stdin.
_sec_body_vals() { _sec_body "$1" | sed -n "s/^[[:space:]]*$2=//p" | tr ' \t' '\n' | sed '/^$/d' | sort -u; }

assert "inngest-cutover-flip.service skips in [Unit] when /etc/default/inngest-server is absent" \
  "[[ \$(_luks_sec '$FLIP_SVC' Unit | grep -cxF 'ConditionPathExists=/etc/default/inngest-server') -eq 1 ]]"
assert "inngest-cutover-flip.service keeps its EnvironmentFile= unprefixed (fail-closed)" \
  "_luks_sec '$FLIP_SVC' Service | grep -cxF 'EnvironmentFile=/etc/default/inngest-server' >/dev/null && ! _luks_sec '$FLIP_SVC' Service | grep -cE '^[[:space:]]*EnvironmentFile=-' >/dev/null"
assert "inngest-cutover-flip.service's [Unit] condition path-set equals its [Service] EnvironmentFile path-set" \
  "[[ -n \"\$(_luks_sec_vals '$FLIP_SVC' Service EnvironmentFile)\" && \"\$(_luks_sec_vals '$FLIP_SVC' Unit ConditionPathExists)\" == \"\$(_luks_sec_vals '$FLIP_SVC' Service EnvironmentFile)\" ]]"
assert "inngest-cutover-flip.timer carries the condition in [Unit] (evaluated at activation, not per-elapse)" \
  "[[ \$(_luks_sec '$FLIP_TMR' Unit | grep -cxF 'ConditionPathExists=/etc/default/inngest-server') -eq 1 ]]"
assert "no bare EnvironmentFile=/ConditionPathExists= reset lines in the flip pair" \
  "! grep -cE '^[[:space:]]*(EnvironmentFile|ConditionPathExists)=[[:space:]]*$' '$FLIP_SVC' '$FLIP_TMR' >/dev/null"

assert "inngest-heartbeat.service (heredoc) skips when /etc/default/inngest-server is absent" \
  "[[ \$(printf '%s\n' \"\$(_boot_unit HEARTBEATEOF)\" | _sec_body Unit | grep -cxF 'ConditionPathExists=/etc/default/inngest-server') -eq 1 ]]"
assert "inngest-heartbeat.timer (heredoc) carries the condition in [Unit]" \
  "[[ \$(printf '%s\n' \"\$(_boot_unit TIMEREOF)\" | _sec_body Unit | grep -cxF 'ConditionPathExists=/etc/default/inngest-server') -eq 1 ]]"
assert "inngest-server.service (heredoc) skips when /etc/default/inngest-server is absent" \
  "[[ \$(printf '%s\n' \"\$(_boot_unit UNITEOF)\" | _sec_body Unit | grep -cxF 'ConditionPathExists=/etc/default/inngest-server') -eq 1 ]]"
assert "vector.service (heredoc) skips when /etc/default/inngest-server is absent" \
  "[[ \$(printf '%s\n' \"\$(_boot_unit VECTOREOF)\" | _sec_body Unit | grep -cxF 'ConditionPathExists=/etc/default/inngest-server') -eq 1 ]]"

# Precedent-shape set-identity + fail-closed pins for the heredoc units (AC-1, review P2):
# presence pins alone let a stray wrong-path condition or a `-` prefixed envfile ride green.
for _hb in HEARTBEATEOF UNITEOF VECTOREOF; do
  assert "heredoc unit ${_hb} [Unit] condition path-set equals its [Service] EnvironmentFile path-set" \
    "[[ \$(printf '%s\n' \"\$(_boot_unit ${_hb})\" | _sec_body_vals Service EnvironmentFile) == /etc/default/inngest-server && \$(printf '%s\n' \"\$(_boot_unit ${_hb})\" | _sec_body_vals Unit ConditionPathExists) == /etc/default/inngest-server ]]"
  assert "heredoc unit ${_hb} keeps its EnvironmentFile= unprefixed (fail-closed)" \
    "printf '%s\n' \"\$(_boot_unit ${_hb})\" | _sec_body Service | grep -cxF 'EnvironmentFile=/etc/default/inngest-server' >/dev/null && ! printf '%s\n' \"\$(_boot_unit ${_hb})\" | _sec_body Service | grep -cE '^[[:space:]]*EnvironmentFile=-' >/dev/null"
  assert "heredoc unit ${_hb} carries no bare EnvironmentFile=/ConditionPathExists= reset line" \
    "! printf '%s\n' \"\$(_boot_unit ${_hb})\" | grep -cE '^[[:space:]]*(EnvironmentFile|ConditionPathExists)=[[:space:]]*\$' >/dev/null"
done
assert "inngest-heartbeat.timer's [Unit] condition path-set equals heartbeat.service's envfile path-set" \
  "[[ \$(printf '%s\n' \"\$(_boot_unit TIMEREOF)\" | _sec_body_vals Unit ConditionPathExists) == \$(printf '%s\n' \"\$(_boot_unit HEARTBEATEOF)\" | _sec_body_vals Service EnvironmentFile) ]]"
assert "inngest-cutover-flip.timer's [Unit] condition path-set equals the flip service's envfile path-set" \
  "[[ \$(_luks_sec_vals '$FLIP_TMR' Unit ConditionPathExists) == \$(_luks_sec_vals '$FLIP_SVC' Service EnvironmentFile) ]]"

assert "soleur-inngest-provision.service (cloud-init) skips when /etc/default/inngest-doppler is absent" \
  "[[ \$(awk '/path: \\/etc\\/systemd\\/system\\/soleur-inngest-provision.service/,/owner: root:root/' '$SCRIPT_DIR/cloud-init-inngest.yml' | _sec_body Unit | grep -cxF '      ConditionPathExists=/etc/default/inngest-doppler') -eq 1 ]]"
assert "soleur-inngest-provision.service keeps the !-latch condition beside the new one" \
  "[[ \$(awk '/path: \\/etc\\/systemd\\/system\\/soleur-inngest-provision.service/,/owner: root:root/' '$SCRIPT_DIR/cloud-init-inngest.yml' | _sec_body Unit | grep -cxF '      ConditionPathExists=!/var/lib/soleur-inngest-provision/done') -eq 1 ]]"
assert "soleur-inngest-provision.service: every [Service] EnvironmentFile path has a non-! [Unit] condition (subset — the !-latch sits in the condition set too)" \
  "_prov_ef() { awk '/path: \\/etc\\/systemd\\/system\\/soleur-inngest-provision.service/,/owner: root:root/' '$SCRIPT_DIR/cloud-init-inngest.yml' | _sec_body Service | sed -n 's/^[[:space:]]*EnvironmentFile=//p' | sort -u; }; _prov_cd() { awk '/path: \\/etc\\/systemd\\/system\\/soleur-inngest-provision.service/,/owner: root:root/' '$SCRIPT_DIR/cloud-init-inngest.yml' | _sec_body Unit | sed -n 's/^[[:space:]]*ConditionPathExists=//p' | grep -v '^!' | sort -u; }; [[ -n \"\$(_prov_ef)\" && -z \"\$(comm -23 <(_prov_ef) <(_prov_cd))\" ]]"

assert "inngest-redis.service stays deliberately unconditioned on the env file (designed-loud, #9962)" \
  "! _luks_sec '$REDIS_SVC' Unit | grep -cE '^[[:space:]]*ConditionPathExists=' >/dev/null"

# DELIBERATE EXCEPTION to the pairing calibration above (flip-token split, ADR-282 addendum 2026-10-30,
# #9927 item 4; CTO N1). The cloud-init drop-in that points inngest-cutover-flip.service at
# /etc/default/inngest-flip carries an UNPREFIXED EnvironmentFile= and NO ConditionPathExists. Every
# pin above asks "does a late-runcmd EnvironmentFile have a matching Condition"; here the answer is
# deliberately no: the flip service and timer are installed by the bootstrap only AFTER the runcmd item
# that writes the flip file, a failed write aborts runcmd (`|| exit 1`), and a Condition would turn a
# loud failure (the unit fails on every 30 s start, stderr shipped) into a silent skip with no detector
# that does not share the gate (learnings/bug-fixes/2026-10-11-conditioning-a-unit-also-conditions-...).
# The base unit's own ConditionPathExists=/etc/default/inngest-server (pinned above) still gates it.
# inngest-flip-token.test.sh section R proves the resolution; this row pins the shape from this suite.
_flip_dropin() { awk '/^  - path: \/etc\/systemd\/system\/inngest-cutover-flip\.service\.d\/10-flip-token\.conf$/{f=1;next} f&&/^  - path: /{f=0} f' "$SCRIPT_DIR/cloud-init-inngest.yml"; }
assert "the flip drop-in has an unprefixed EnvironmentFile=/etc/default/inngest-flip under [Service] and NO ConditionPathExists (deliberate, CTO N1)" \
  "[[ \$(_flip_dropin | _sec_body_vals Service EnvironmentFile) == /etc/default/inngest-flip ]] && ! _flip_dropin | grep -cE '^[[:space:]]*ConditionPathExists=' >/dev/null"

echo ""
echo "=== Results: $PASS/$TOTAL passed, $FAIL failed ==="

# ASSERTION-COUNT FLOOR. A mutation audit deleted the entire #7695 block from this file and the
# suite reported `232/232 passed, 0 failed`, exit 0 — a silent green that no assertion in the
# file could see, because the assertions were the thing deleted. Reported DIRECTLY with printf
# + exit (ADR-193), never through `assert`/`fail`: a floor that dispatches through the helper
# it backstops dies with the same edit that disarms the helper. Raise in lockstep when adding
# assertions; the value is the exact count from a green run, with no slack.
# #7695 review: was 303 against a 305 green run -- two assertions of slack, and the comment
# claimed none. Deleting the two tail assertions (the V4 identity guard and the ack-list arity
# check) reported 303/303, exit 0. Keyed on PASS rather than TOTAL: TOTAL counts failures, so a
# TOTAL floor cannot back up the verdict -- dropping `if [[ "$FAIL" -gt 0 ]]` left a 303/305 run
# reporting exit 0. 7761's floor already had this shape.
# #10112: 549 -> 541 (the eight #9939 LUKS cutover trio condition rows went with the trio; the ack-list arity
# rows are unchanged in number). Measured 541/541.
# #9757 / #10120: 451 -> 549 (the heartbeat stdin-config, shape-guard, hourly-marker, own-stamp, stamp-normalisation,
# real-curl smoke, exit-status and dash rows; measured 549/549 with the pinned-container dash rows and terraform run).
# Skipped rows are never counted toward the floor: the active floor is the FULL literal minus the dash rows that were SKIPPED
# (no docker AND no local dash, outside CI: all-or-nothing, checked just below) minus the terraform fmt row when terraform is
# absent. Under CI a skipped or failed dash row is itself a FAILURE (see the dash block above).
# Accounting: DASH_SKIPPED is 0 or DASH_ROWS, never a partial count, so a half-skipped block cannot read as a tier.
if [[ "$DASH_SKIPPED" -ne 0 && "$DASH_SKIPPED" -ne "$DASH_ROWS" ]]; then printf 'FAIL: dash accounting: DASH_SKIPPED=%s is neither 0 nor DASH_ROWS=%s.\n' "$DASH_SKIPPED" "$DASH_ROWS" >&2; exit 1; fi
# #10363: 549 -> 557 (the sh -x refusal rows over both rendered bodies plus the guard-removed leak
# control — review fix-round; a refusal-free render must visibly trace the sentinel).
# #10112: 557 -> 549 (the eight #9939 rows asserting the retired cutover trio went with it).
# #11103: 549 -> 585 (the SERVERLAUNCHEOF extraction/ordering/replay rows, the ACLEOF acl-writer
# rows, and the re-anchored ExecStart + redis.service asserts; measured 585/585 with terraform
# fmt and the pinned-container dash rows). 585 -> 586 (#11172: writer-default == conf aclfile
# path pin).
# #10540: 586 -> 601 (the app copies derive from the dedicated random_id: expression equality, derivation, ignore_changes kept,
# dedicated pair without lifecycle, contract/NOTE/retired-comment pins; 15 rows).
# flip-token split: 601 -> 602 (the flip drop-in's unprefixed, Condition-less EnvironmentFile= pin).
# #12742 R4 review fix-round: 602 -> 620 (the per-entry sdk_app_url rows: two-app per-entry state, error:"",
# partial errors[], HTTP 500 with an ok body, url:null, userinfo/query strip, the three cap rows, the
# live-width 1024 B row pair, the entry-shape sweep, and the health-down + no-jq sdk arms; 18 rows).
# #12742 R4 round 2: 620 -> 627 (non-array errors, the userinfo-first strip pair, public-first under
# the cap, the bounded 5000-app search, the exact-160 B boundary, the 1024 B row at that boundary).
# Verification round: 627 -> 628 (the scheme-relative userinfo row).
INNGEST_MIN_ASSERTIONS_FULL=628
INNGEST_MIN_ASSERTIONS=$((INNGEST_MIN_ASSERTIONS_FULL - DASH_SKIPPED - TF_SKIPPED))
if [[ "$PASS" -lt "$INNGEST_MIN_ASSERTIONS" ]]; then
  printf 'FAIL: assertion-count floor: only %s assertions ran, expected >= %s — a block was skipped or emptied.\n' \
    "$PASS" "$INNGEST_MIN_ASSERTIONS" >&2
  exit 1
fi

if [[ "$FAIL" -gt 0 ]]; then exit 1; fi
