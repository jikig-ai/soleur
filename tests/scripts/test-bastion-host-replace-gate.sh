#!/usr/bin/env bash
# Mutation matrix for tests/scripts/lib/bastion-host-replace-gate.sh (Guard 1, #12879; ADR-327 step 2b).
# The workflow's wiring (step order, if: strings, the plan chain, the -replace branch) is pinned by
# executing its steps in tests/scripts/test-bastion-host-replace-workflow.sh (Q-R4), not by grep here.
#
# PROPERTY. A bastion-host-replace apply runs only on a plan that matches one of two arms:
#   replace   the plan destroys exactly the one live soleur-bastion whose id the dispatch pin, the
#             Hetzner API and the plan's before.id agree on (compared as strings), recreates it,
#             recreates its NIC at 10.0.1.70 and re-binds its zero-rule firewall attachment by id;
#   recovery  (pin `none`) the plan creates the server only when neither state nor the API holds any
#             soleur-bastion.
# On both arms the firewall's LIVE binding (hcloud_firewall.bastion's after.apply_to, which the provider's
# Read fills) is what an attachment update can unbind (Q-R1/Q-R2 as amended 2026-11-28 on measurement): the
# pinned server alone or nothing (replace), nothing at all (recovery). before.server_ids never shrinks on
# refresh, so its values do not gate; it must be readable, label-free and of this firewall.
# In both arms the host key and the firewall are exactly no-op and nothing outside
# bastion-resources.txt changes. That includes betteruptime_heartbeat.bastion (Guard 2, #13113): the server's
# user_data references it, so every canonical plan carries it first, exactly no-op.
#
# Fixtures are synthesized (ADR-322) with the real types and shapes: a STRING before.id in the plan, a
# NUMERIC id in the Hetzner document, and the firewall and attachment exactly as provider hcloud 1.63.0 (the
# locked version) plans them against a fake API: a healthy bound firewall is no-op with apply_to
# [{"label_selector":"","server":<id>}], the attachment's before.label_selectors is [], and its
# after.server_ids is wholly unknown (row 1b holds the other accepted rendering, [null] with [true]). Every
# RED row names the ABORT substring it expects; the substring is matched against ABORT lines only.
#
# ANTI-VACUITY. `cases` moves at every assertion; H1 re-runs every RED row against a gate replaced by
# `return 0` and requires each to flip; every helper that owns a verdict (row, irow, nrow, scratch_row,
# gmrow, gprow, the H1 predicate) is driven once with a must-fail input and must report the failure
# (CONTROLS, below); the floors and passes+fails==cases are reported by printf + exit 1, never through
# fail() (ADR-193).
#
# Run: bash tests/scripts/test-bastion-host-replace-gate.sh
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${DIR}/../.." && pwd)"
GATE="${ROOT}/tests/scripts/lib/bastion-host-replace-gate.sh"
COMMON="${ROOT}/tests/scripts/lib/bastion-gate-common.sh"

cases=0
passes=0
fails=0
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL %s\n' "$1"; [[ -z "${2:-}" ]] || printf '       %s\n' "$(head -c 900 <<<"$2")"; }

# INSTRUMENT SELF-TEST (ADR-193): both helpers must move their own counter and only it.
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail)" >/dev/null
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then
  printf 'FATAL: INSTRUMENT BROKEN (passes=%d fails=%d after one call each)\n' "$passes" "$fails" >&2
  exit 2
fi
passes=0
fails=0

harness() { printf 'HARNESS: %s\n' "$1" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || harness "jq is required"
command -v python3 >/dev/null 2>&1 || harness "python3 is required"
REAL_CURL="$(command -v curl)" || harness "curl is required (the F8-N rows run the real one against loopback)"
WORK="$(mktemp -d "${TMPDIR}/bhrg.XXXXXXXX")" || harness "mktemp failed"
# shellcheck source=apps/web-platform/infra/lib/apt-bounded.sh
source "${ROOT}/apps/web-platform/infra/lib/apt-bounded.sh"  # assert_fixture_dir (the P1b fixture ratchet's recognised guard)
case "$WORK" in /*/bhrg.*) : ;; *) harness "mktemp returned '$WORK'" ;; esac
CG_SRV_PID=""  # the F8-N loopback server; the one EXIT trap stops it on every path
trap '[[ -z "$CG_SRV_PID" ]] || kill "$CG_SRV_PID" 2>/dev/null; rm -rf "${WORK:?}"' EXIT
# Every gate output any row captures is appended here, for the key-marker row at the end.
ALL_OUT="$WORK/all-gate-output.txt"; : > "$ALL_OUT"

GATE_PRESENT=0
if [[ -f "$GATE" ]]; then
  # shellcheck source=tests/scripts/lib/bastion-host-replace-gate.sh
  source "$GATE"
  declare -F bastion_host_replace_gate >/dev/null && declare -F bastion_replace_identity >/dev/null && GATE_PRESENT=1
fi
# RED until the gate exists: every row then fails on the missing function, never skips.
if [[ "$GATE_PRESENT" != 1 ]]; then
  bastion_host_replace_gate() { echo "bastion_host_replace_gate: NOT IMPLEMENTED"; return 99; }
  bastion_replace_identity() { echo "bastion_replace_identity: NOT IMPLEMENTED"; return 99; }
  bastion_replace_next_dispatch() { echo "bastion_replace_next_dispatch: NOT IMPLEMENTED"; return 99; }
fi
# DR-1 (#12867 J-a): RED until it exists.
declare -F bastion_replace_jump_refusal >/dev/null || bastion_replace_jump_refusal() { echo "bastion_replace_jump_refusal: NOT IMPLEMENTED"; return 99; }
GATE_FN=bastion_host_replace_gate

PIN=61234567
OTHER=70000000
MARK=SYNTHETIC-KEY-MARKER
# ── The canonical replace plan (string before.id, numeric NIC/attachment ids, every key field marked) ──
cat > "$WORK/replace.json" <<JSON
{
  "format_version": "1.2",
  "prior_state": {"values": {"root_module": {"resources": [
    {"address": "tls_private_key.bastion_host_ssh", "type": "tls_private_key",
     "values": {"algorithm": "ED25519", "private_key_openssh": "${MARK}-openssh", "private_key_pem": "${MARK}-pem",
                "private_key_pem_pkcs8": "${MARK}-pkcs8", "public_key_openssh": "ssh-ed25519 AAAA"}},
    {"address": "hcloud_server.bastion", "type": "hcloud_server",
     "values": {"id": "${PIN}", "name": "soleur-bastion", "server_type": "cpx12"}}
  ]}}},
  "resource_changes": [
    {"address": "tls_private_key.bastion_host_ssh", "type": "tls_private_key",
     "change": {"actions": ["no-op"],
                "before": {"algorithm": "ED25519", "private_key_openssh": "${MARK}-openssh", "private_key_pem": "${MARK}-pem", "private_key_pem_pkcs8": "${MARK}-pkcs8"},
                "after": {"algorithm": "ED25519", "private_key_openssh": "${MARK}-openssh", "private_key_pem": "${MARK}-pem", "private_key_pem_pkcs8": "${MARK}-pkcs8"},
                "after_unknown": {}}},
    {"address": "hcloud_firewall.bastion", "type": "hcloud_firewall",
     "change": {"actions": ["no-op"],
                "before": {"id": "9001", "name": "soleur-bastion", "rule": [], "apply_to": [{"label_selector": "", "server": ${PIN}}], "labels": {"app": "soleur-web-platform", "role": "bastion"}},
                "after": {"id": "9001", "name": "soleur-bastion", "rule": [], "apply_to": [{"label_selector": "", "server": ${PIN}}], "labels": {"app": "soleur-web-platform", "role": "bastion"}},
                "after_unknown": {}}},
    {"address": "hcloud_server.bastion", "type": "hcloud_server",
     "change": {"actions": ["delete", "create"],
                "before": {"id": "${PIN}", "name": "soleur-bastion", "server_type": "cpx12", "labels": {"app": "soleur-web-platform", "role": "bastion"}, "firewall_ids": []},
                "after": {"name": "soleur-bastion", "server_type": "cpx12", "labels": {"app": "soleur-web-platform", "role": "bastion"}, "firewall_ids": null},
                "after_unknown": {"id": true, "ipv4_address": true}}},
    {"address": "hcloud_server_network.bastion", "type": "hcloud_server_network",
     "change": {"actions": ["delete", "create"],
                "before": {"id": "${PIN}-5001", "server_id": ${PIN}, "ip": "10.0.1.70", "subnet_id": "5001-10.0.1.0/24"},
                "after": {"ip": "10.0.1.70", "subnet_id": "5001-10.0.1.0/24"},
                "after_unknown": {"id": true, "server_id": true}}},
    {"address": "hcloud_firewall_attachment.bastion", "type": "hcloud_firewall_attachment",
     "change": {"actions": ["update"],
                "before": {"id": "9001", "firewall_id": 9001, "server_ids": [${PIN}], "label_selectors": []},
                "after": {"id": "9001", "firewall_id": 9001, "label_selectors": []},
                "after_unknown": {"label_selectors": [], "server_ids": true}}}
  ],
  "configuration": {"root_module": {"resources": [
    {"address": "hcloud_server.bastion", "expressions": {"name": {"constant_value": "soleur-bastion"}}},
    {"address": "hcloud_firewall.bastion", "expressions": {
      "labels": {"constant_value": {"app": "soleur-web-platform", "role": "bastion"}}, "name": {"constant_value": "soleur-bastion"}}},
    {"address": "hcloud_firewall_attachment.bastion", "expressions": {
      "firewall_id": {"references": ["hcloud_firewall.bastion.id", "hcloud_firewall.bastion"]},
      "server_ids": {"references": ["hcloud_server.bastion.id", "hcloud_server.bastion"]}}}
  ]}}
}
JSON
jq -e '.resource_changes | length == 5' "$WORK/replace.json" >/dev/null || harness "replace fixture is not valid JSON"
# ── The heartbeat the server's user_data references (#13113, Guard 2) ───────────────────────────
# betteruptime_heartbeat.bastion is created by the per-merge apply and is NOT in bastion-resources.txt: it is
# upstream of hcloud_server.bastion (its URL is rendered into user_data), so a scoped bastion plan carries it
# and it must be exactly no-op. Every entry below is the resource_changes entry provider better-uptime 0.20.17
# (the locked version) and terraform 1.10.5 (the workflows' version) planned on 2026-11-29 against a fake local
# API, with only the id and the URL token synthetic: `noop` (born paused), `live` (the monitor unpaused at
# the API, `paused` ignored), `create` (absent from state) and `update` (grace drifted at the API).
cat > "$WORK/hb-base.json" <<'JSON'
{"noop": {"call": false, "created_at": "2026-11-29T00:00:00.000Z", "critical_alert": false, "email": true, "grace": 1200,
          "heartbeat_group_id": 0, "id": "77001", "maintenance_days": [], "maintenance_from": "", "maintenance_timezone": "UTC",
          "maintenance_to": "", "name": "soleur-bastion-prd", "paused": true, "paused_at": "2026-11-29T00:00:00.000Z",
          "period": 60, "policy_id": "", "push": false, "sms": false, "sort_index": 0, "status": "paused",
          "team_name": "Your team", "team_wait": 0, "updated_at": "2026-11-29T00:00:00.000Z",
          "url": "https://uptime.betterstack.com/api/v1/heartbeat/@BEAT@"},
 "create": {"call": false, "email": true, "grace": 1200, "name": "soleur-bastion-prd", "paused": true, "period": 60,
            "policy_id": null, "push": false, "sms": false, "team_name": "Your team", "team_wait": 0},
 "create_unknown": {"created_at": true, "critical_alert": true, "heartbeat_group_id": true, "id": true, "maintenance_days": true,
                    "maintenance_from": true, "maintenance_timezone": true, "maintenance_to": true, "paused_at": true,
                    "sort_index": true, "status": true, "updated_at": true, "url": true}}
JSON
jq --arg beat "${MARK}-beat" '
  def entry($actions; $before; $after; $unknown; $bs): {address: "betteruptime_heartbeat.bastion", mode: "managed",
    type: "betteruptime_heartbeat", name: "bastion", provider_name: "registry.terraform.io/betterstackhq/better-uptime",
    change: {actions: $actions, before: $before, after: $after, after_unknown: $unknown,
             before_sensitive: $bs, after_sensitive: {maintenance_days: []}}};
  (.noop | .url |= sub("@BEAT@"; $beat)) as $n
  | ($n + {paused: false, paused_at: "", status: "up", updated_at: "2026-11-29T01:00:00.000Z"}) as $l
  | {noop: entry(["no-op"]; $n; $n; {}; {maintenance_days: []}),
     live: entry(["no-op"]; $l; $l; {}; {maintenance_days: []}),
     create: entry(["create"]; null; .create; .create_unknown; false),
     update: entry(["update"]; $l + {grace: 300}; $l; {}; {maintenance_days: []})}' "$WORK/hb-base.json" > "$WORK/hb.json" \
  || harness "heartbeat fixture edit failed"
# Every canonical plan (the recovery plan is derived from this one) carries it first; its URL carries the marker,
# so the key-marker row at the end also proves that no gate output prints it.
jq --slurpfile h "$WORK/hb.json" '.resource_changes = [$h[0].noop] + .resource_changes' "$WORK/replace.json" > "$WORK/replace-hb.json" \
  && mv "$WORK/replace-hb.json" "$WORK/replace.json" || harness "heartbeat fixture did not land in the replace plan"
# ── The canonical recovery plan (the destroy landed, the create did not, as the provider plans it): no
# server in state, a bare create, the firewall bound to nothing, the attachment's before still the dead id ──
jq '.prior_state.values.root_module.resources |= map(select(.address != "hcloud_server.bastion"))
  | .resource_changes |= map(
      if .address == "hcloud_server.bastion" then .change.actions = ["create"] | .change.before = null
      elif .address == "hcloud_server_network.bastion" then .change.actions = ["create"] | .change.before = null
      elif .address == "hcloud_firewall.bastion" then .change.before.apply_to = [] | .change.after.apply_to = []
      else . end)' "$WORK/replace.json" > "$WORK/recovery.json" || harness "recovery fixture edit failed"
# ── The Hetzner documents ──
printf '{"servers":[{"id":%s,"name":"soleur-bastion","status":"running","labels":{"app":"soleur-web-platform","role":"bastion"}}],"meta":{"pagination":{"total_entries":1}}}\n' "$PIN" > "$WORK/api1.json"
printf '{"servers":[],"meta":{"pagination":{"total_entries":0}}}\n' > "$WORK/api0.json"

# FIXTURE TYPE SELF-CHECK: the real types, or the tostring rows prove nothing.
cases=$((cases + 1))
if jq -e '(.prior_state.values.root_module.resources[] | select(.address == "hcloud_server.bastion") | .values.id | type) == "string"
   and ([.resource_changes[] | select(.address == "hcloud_server.bastion") | .change.before.id | type] == ["string"])
   and ([.resource_changes[] | select(.address == "hcloud_firewall_attachment.bastion") | .change.before.server_ids | map(type)] == [["number"]])
   and ([.resource_changes[] | select(.address == "hcloud_firewall_attachment.bastion") | .change | (.after | has("server_ids")), .after_unknown.server_ids, .before.label_selectors] == [false, true, []])
   and ([.resource_changes[] | select(.address == "hcloud_firewall.bastion") | .change | .before.apply_to, .after.apply_to] == [[{label_selector: "", server: '"$PIN"'}], [{label_selector: "", server: '"$PIN"'}]])
   and ([.configuration.root_module.resources[] | select(.address == "hcloud_firewall.bastion") | .expressions | has("apply_to")] == [false])' "$WORK/replace.json" >/dev/null \
   && jq -e '(.servers[0].id | type) == "number"' "$WORK/api1.json" >/dev/null; then
  pass "fixture types: string before.id and prior_state id, numeric API id, [<number>] before.server_ids, wholly unknown after, live apply_to [{"", <number>}]"
else
  fail "fixture types: string before.id and prior_state id, numeric API id, [<number>] before.server_ids, wholly unknown after, live apply_to [{"", <number>}]"
fi

# mk runs inside $(...), so a shell counter would never persist: every fixture gets its own mktemp name,
# or a stored path (a row reused by a mutation row below) would be overwritten by the next mk.
mk() { # <base-file> <jq-edit> -> path of the mutated document
  local f
  f="$(mktemp "$WORK/f.XXXXXXXX")" || harness "mktemp failed"
  jq "$2" "$1" > "$f" || harness "fixture edit failed: $2"
  printf '%s' "$f"
}
# hb <base-plan> <noop|live|create|update>: the plan with the heartbeat's entry (the FIRST one) swapped for that shape.
hb() {
  local f
  f="$(mktemp "$WORK/f.XXXXXXXX")" || harness "mktemp failed"
  jq --arg s "$2" --slurpfile h "$WORK/hb.json" '.resource_changes |= map(if .address == "betteruptime_heartbeat.bastion" then $h[0][$s] else . end)' "$1" > "$f" \
    && jq -e --arg s "$2" --slurpfile h "$WORK/hb.json" '[.resource_changes[] | select(.address == "betteruptime_heartbeat.bastion")] == [$h[0][$s]]' "$f" >/dev/null \
    || harness "heartbeat shape $2 did not land"
  printf '%s' "$f"
}
R="$WORK/replace.json"; V="$WORK/recovery.json"; A1="$WORK/api1.json"; A0="$WORK/api0.json"
SET='def set($a; f): .resource_changes |= map(if .address == $a then f else . end);'
DROP='def drop($a): .resource_changes |= map(select(.address != $a));'
ADD='def add(r): .resource_changes += [r];'

RED_ROWS=()
# row <label> <PASS|RED> <plan-file> <pin> <api-file> [message-substring]
row() {
  local label="$1" want="$2" plan="$3" pin="$4" api="$5" msg="${6:-}" out rc abort
  cases=$((cases + 1))
  out="$("$GATE_FN" "$plan" "$pin" "$api" 2>&1)"; rc=$?
  printf '%s\n' "$out" >> "$ALL_OUT"
  abort="$(awk '/ABORT/' <<<"$out")"
  [[ "$want" == RED ]] && RED_ROWS+=("$label|$plan|$pin|$api|$msg")
  if [[ "$want" == PASS ]]; then
    if [[ "$rc" -eq 0 && "$out" == *"PASS"* ]]; then pass "$label"; else fail "$label (want PASS, rc=$rc)" "$out"; fi
  else
    if [[ "$rc" -eq 1 && -n "$abort" && ( -z "$msg" || "$abort" == *"$msg"* ) ]]; then pass "$label"; else fail "$label (want RED rc=1${msg:+ with an ABORT line naming '$msg'}, rc=$rc)" "$out"; fi
  fi
}

ATT_UNBOUND="hcloud_firewall_attachment.bastion does not end this plan binding"
echo "Guard 1 matrix"
row "1: the canonical replace (a healthy bound firewall, API id = pin = before.id) passes" PASS "$R" "$PIN" "$A1"
row "1b: the attachment's server_ids [null] with after_unknown [true] passes" PASS \
  "$(mk "$R" "$SET"' set("hcloud_firewall_attachment.bastion"; .change.after.server_ids = [null] | .change.after_unknown.server_ids = [true])')" "$PIN" "$A1"
row "1c: [true] with after.server_ids omitted (an inconsistent shape)" RED \
  "$(mk "$R" "$SET"' set("hcloud_firewall_attachment.bastion"; .change.after_unknown.server_ids = [true])')" "$PIN" "$A1" "$ATT_UNBOUND"
row "2: the canonical recovery (pin none, API 0, no server in state, a stale before.server_ids) passes" PASS "$V" none "$A0"
row "2b: recovery with the attachment created rather than updated passes" PASS \
  "$(mk "$V" "$SET"' set("hcloud_firewall_attachment.bastion"; .change.actions = ["create"] | .change.before = null)')" none "$A0"
row "3: the replace plan with resource_changes reversed passes" PASS "$(mk "$R" '.resource_changes |= reverse')" "$PIN" "$A1"
row "3a: the partial-replace re-dispatch (NIC a bare create at 10.0.1.70) passes" PASS \
  "$(mk "$R" "$SET"' set("hcloud_server_network.bastion"; .change.actions = ["create"] | .change.before = null)')" "$PIN" "$A1"
row "3c: data-source reads and an unrelated no-op beside the replace pass" PASS \
  "$(mk "$R" '.resource_changes += [{address: "data.hcloud_server_type.bastion", type: "hcloud_server_type", change: {actions: ["read"], before: null, after: {}, after_unknown: {}}}, {address: "hcloud_network.main", type: "hcloud_network", change: {actions: ["no-op"], before: {}, after: {}, after_unknown: {}}}]')" "$PIN" "$A1"
row "3b: the attachment no-op (still bound to the deleted id)" RED \
  "$(mk "$R" "$SET"' set("hcloud_firewall_attachment.bastion"; .change.actions = ["no-op"])')" "$PIN" "$A1" "ACTION NOT ALLOWED: hcloud_firewall_attachment.bastion"
row "4: pin != API id (API = before.id)" RED "$R" 11111111 "$A1" "IDENTITY MISMATCH"
row "5: pin = API id != before.id" RED \
  "$(mk "$R" "$SET"' set("hcloud_server.bastion"; .change.before.id = "'"$OTHER"'")')" "$PIN" "$A1" "IDENTITY MISMATCH"
row "5b: pin = before.id, API id differs from both" RED "$R" "$PIN" "$(mk "$A1" ".servers[0].id = $OTHER")" "IDENTITY MISMATCH"
row "6: the API holds two soleur-bastion servers" RED "$R" "$PIN" "$(mk "$A1" '.servers += [.servers[0] | .id = '"$OTHER"']')" "refusing to guess"
row "7: the API server's role label is not bastion" RED "$R" "$PIN" "$(mk "$A1" '.servers[0].labels.role = "web"')" "API ROLE MISMATCH"
row "7b: the API server's name is not exactly soleur-bastion" RED "$R" "$PIN" "$(mk "$A1" '.servers[0].name = "soleur-bastion-old"')" "API NAME MISMATCH"
row "7c: the API server's id is not numeric" RED "$R" "$PIN" "$(mk "$A1" '.servers[0].id = "61234567x"')" "API ID NOT NUMERIC"
row "8: the API document has no .servers key" RED "$R" "$PIN" "$(mk "$A1" 'del(.servers)')" "HETZNER DOCUMENT UNREADABLE"
row "8b: the API document's .servers is not an array" RED "$R" "$PIN" "$(mk "$A1" '.servers = {}')" "HETZNER DOCUMENT UNREADABLE"
printf 'not json' > "$WORK/api-garbage.json"
row "8c: the API document is unparseable" RED "$R" "$PIN" "$WORK/api-garbage.json" "HETZNER DOCUMENT UNREADABLE"
row "8d: the API document is missing" RED "$R" "$PIN" "$WORK/api-nope.json" "HETZNER DOCUMENT UNREADABLE"
row "8e: on the recovery arm, a missing .servers is not zero servers" RED "$V" none "$(mk "$A0" 'del(.servers)')" "HETZNER DOCUMENT UNREADABLE"
row "9: pin none while the API still holds a soleur-bastion (lost state, #13117)" RED "$V" none "$A1" "#13117"
RECOVERY_PRIOR="$(mk "$V" '.prior_state.values.root_module.resources += [{address: "hcloud_server.bastion", type: "hcloud_server", values: {id: "'"$PIN"'"}}]')"
row "10: pin none while prior_state still holds hcloud_server.bastion" RED "$RECOVERY_PRIOR" none "$A0" "RECOVERY REFUSED"
row "10b: pin none while the plan's server carries a before (state holds it)" RED "$(mk "$V" "$SET"' set("hcloud_server.bastion"; .change.actions = ["delete","create"] | .change.before = {id: "'"$PIN"'"})')" none "$A0" "RECOVERY REFUSED"
row "11: pin = id but the server is a bare create (before null)" RED \
  "$(mk "$R" "$SET"' set("hcloud_server.bastion"; .change.actions = ["create"] | .change.before = null)')" "$PIN" "$A1" "IDENTITY MISMATCH"
row "12: the host key is updated (#13116)" RED "$(mk "$R" "$SET"' set("tls_private_key.bastion_host_ssh"; .change.actions = ["update"])')" "$PIN" "$A1" "#13116"
row "12b: the host key is replaced (#13116)" RED "$(mk "$R" "$SET"' set("tls_private_key.bastion_host_ssh"; .change.actions = ["delete","create"])')" "$PIN" "$A1" "#13116"
row "12c: the host key is created (a key regenerated after lost state, #13116)" RED \
  "$(mk "$R" "$SET"' set("tls_private_key.bastion_host_ssh"; .change.actions = ["create"] | .change.before = null)')" "$PIN" "$A1" "#13116"
row "13: the firewall is updated in place (a rule added)" RED \
  "$(mk "$R" "$SET"' set("hcloud_firewall.bastion"; .change.actions = ["update"] | .change.after.rule = [{direction: "in", protocol: "tcp", port: "22", source_ips: ["0.0.0.0/0"]}])')" "$PIN" "$A1" "ACTION NOT ALLOWED: hcloud_firewall.bastion"
row "14: the NIC is planned at another private IP" RED "$(mk "$R" "$SET"' set("hcloud_server_network.bastion"; .change.after.ip = "10.0.1.71")')" "$PIN" "$A1" "does not pin the private IP 10.0.1.70 (planned: 10.0.1.71)"
row "14b: the NIC's IP is unknown at plan time" RED "$(mk "$R" "$SET"' set("hcloud_server_network.bastion"; .change.after.ip = null | .change.after_unknown.ip = true)')" "$PIN" "$A1" "does not pin the private IP 10.0.1.70"
row "15: the attachment binding references another server" RED \
  "$(mk "$R" '.configuration.root_module.resources |= map(if .address == "hcloud_firewall_attachment.bastion" then .expressions.server_ids.references = ["hcloud_server.git_data.id","hcloud_server.git_data"] else . end)')" "$PIN" "$A1" "$ATT_UNBOUND"
row "16: the attachment sets label_selectors" RED \
  "$(mk "$R" "$SET"' set("hcloud_firewall_attachment.bastion"; .change.after.label_selectors = ["role=web"])')" "$PIN" "$A1" "LABEL BINDING: hcloud_firewall_attachment.bastion sets label_selectors"
row "16b: the firewall is bound by a label selector" RED \
  "$(mk "$R" "$SET"' set("hcloud_firewall.bastion"; .change.after.apply_to = [{label_selector: "role=web", server: null}])')" "$PIN" "$A1" "LIVE BINDING: hcloud_firewall.bastion"
row "17: hcloud_server.web[\"web-1\"] delete-and-create added" RED \
  "$(mk "$R" "$ADD add({address: \"hcloud_server.web[\\\"web-1\\\"]\", type: \"hcloud_server\", change: {actions: [\"delete\",\"create\"], before: {id: \"111\"}, after: {}, after_unknown: {}}})")" "$PIN" "$A1" "out-of-scope"
HB_THEN_FOREIGN="$(mk "$R" "$ADD add({address: \"hcloud_network.main\", type: \"hcloud_network\", change: {actions: [\"no-op\"], before: {}, after: {}, after_unknown: {}}}) | add({address: \"hcloud_firewall.web\", type: \"hcloud_firewall\", change: {actions: [\"update\"], before: {}, after: {rule: []}, after_unknown: {}}})")"
row "18 (G2-4): the heartbeat no-op first and a compliant extra no-op, then a second foreign address updated, refuses naming the second" RED "$HB_THEN_FOREIGN" "$PIN" "$A1" "1 out-of-scope change(s): hcloud_firewall.web [\"update\"]"
row "19: a forget of an out-of-list address" RED \
  "$(mk "$R" "$ADD add({address: \"hcloud_server.git_data\", type: \"hcloud_server\", change: {actions: [\"forget\"], before: {}, after: null, after_unknown: {}}})")" "$PIN" "$A1" "out-of-scope"
row "19b: a forget of a listed address (the NIC)" RED "$(mk "$R" "$SET"' set("hcloud_server_network.bastion"; .change.actions = ["forget"])')" "$PIN" "$A1" "ACTION NOT ALLOWED: hcloud_server_network.bastion"
row "21: the replacement's after.server_type is not cpx12" RED "$(mk "$R" "$SET"' set("hcloud_server.bastion"; .change.after.server_type = "cx33")')" "$PIN" "$A1" "REPLACEMENT SHAPE: after.server_type"
row "21b: the replacement's after.name is not soleur-bastion" RED "$(mk "$R" "$SET"' set("hcloud_server.bastion"; .change.after.name = "soleur-bastion-2")')" "$PIN" "$A1" "REPLACEMENT SHAPE: after.name"
row "21c: the replacement's after.labels.role is not bastion" RED "$(mk "$R" "$SET"' set("hcloud_server.bastion"; .change.after.labels.role = "web")')" "$PIN" "$A1" "REPLACEMENT SHAPE: after.labels.role"
row "21d: on the recovery arm, the server's after.server_type is not cpx12" RED "$(mk "$V" "$SET"' set("hcloud_server.bastion"; .change.after.server_type = "cx33")')" none "$A0" "REPLACEMENT SHAPE: after.server_type"
row "22: inline firewall_ids on the server" RED "$(mk "$R" "$SET"' set("hcloud_server.bastion"; .change.after.firewall_ids = [1])')" "$PIN" "$A1" "firewall_ids inline"
row "23: pin argument 0" RED "$R" 0 "$A1" "pin argument malformed"
row "23b: pin argument 12a" RED "$R" 12a "$A1" "pin argument malformed"
row "23c: pin argument empty" RED "$R" "" "$A1" "pin argument malformed"
row "23d: pin argument with a jq injection" RED "$R" '1) or true or (1' "$A1" "pin argument malformed"
row "24: a plan with no resource_changes (preamble)" RED "$(mk "$R" 'del(.resource_changes)')" "$PIN" "$A1" "no resource_changes array"
row "24b: an unclassifiable entry (empty actions)" RED \
  "$(mk "$R" "$ADD add({address: \"hcloud_server.web[\\\"web-1\\\"]\", type: \"hcloud_server\", change: {actions: [], before: {}, after: null}})")" "$PIN" "$A1" "unclassifiable"
printf 'not json' > "$WORK/garbage.json"
row "24c: an unparseable plan" RED "$WORK/garbage.json" "$PIN" "$A1"
echo "Deepen additions"
row "an attachment update whose known after.server_ids is still the old id" RED \
  "$(mk "$R" "$SET"' set("hcloud_firewall_attachment.bastion"; .change.after.server_ids = ['"$PIN"'] | .change.after_unknown.server_ids = [false])')" "$PIN" "$A1" "ATTACHMENT NOT RE-BOUND"
row "the server deleted with no create" RED "$(mk "$R" "$SET"' set("hcloud_server.bastion"; .change.actions = ["delete"])')" "$PIN" "$A1" "ACTION NOT ALLOWED: hcloud_server.bastion"
row "the NIC deleted with no create" RED "$(mk "$R" "$SET"' set("hcloud_server_network.bastion"; .change.actions = ["delete"])')" "$PIN" "$A1" "ACTION NOT ALLOWED: hcloud_server_network.bastion"
row "the server create-before-destroy (no create_before_destroy is declared)" RED "$(mk "$R" "$SET"' set("hcloud_server.bastion"; .change.actions = ["create","delete"])')" "$PIN" "$A1" "ACTION NOT ALLOWED: hcloud_server.bastion"
row "the NIC's before.server_id is another server (web-1's NIC mapped onto the bastion address)" RED \
  "$(mk "$R" "$SET"' set("hcloud_server_network.bastion"; .change.before.server_id = '"$OTHER"')')" "$PIN" "$A1" "NIC BEFORE PIN"
row "the NIC's before.ip is not 10.0.1.70" RED "$(mk "$R" "$SET"' set("hcloud_server_network.bastion"; .change.before.ip = "10.0.1.99")')" "$PIN" "$A1" "NIC BEFORE PIN"
echo "Guard 2 (#13113): betteruptime_heartbeat.bastion, when present, is exactly no-op"
# FIXTURE SELF-CHECK: the rows prove nothing unless both canonical plans carry it, first, as a no-op.
cases=$((cases + 1))
if jq -es 'all(.[]; (.resource_changes[0] | [.address, .change.actions, (.change.before == .change.after), (.change.after.id | type), .change.after.paused])
      == ["betteruptime_heartbeat.bastion", ["no-op"], true, "string", true] and (.resource_changes | length) == 6)' "$R" "$V" >/dev/null; then
  pass "G2 fixture: the replace and recovery plans carry the heartbeat first, exactly no-op, beside the five listed addresses"
else
  fail "G2 fixture: the replace and recovery plans carry the heartbeat first, exactly no-op, beside the five listed addresses"
fi
PARTIAL="$(mk "$R" "$SET"' set("hcloud_server_network.bastion"; .change.actions = ["create"] | .change.before = null)')"
row "G2-1: replace arm, the monitor unpaused at the API (no-op, paused ignored) passes" PASS "$(hb "$R" live)" "$PIN" "$A1"
row "G2-1: the partial-replace re-dispatch beside a live, unpaused heartbeat (no-op) passes" PASS "$(hb "$PARTIAL" live)" "$PIN" "$A1"
row "G2-1: recovery arm, the monitor unpaused at the API (no-op, paused ignored) passes" PASS "$(hb "$V" live)" none "$A0"
HB_CREATE="$(hb "$R" create)"
row "G2-2: replace arm, the heartbeat planned as a create refuses, naming it" RED "$HB_CREATE" "$PIN" "$A1" '1 out-of-scope change(s): betteruptime_heartbeat.bastion ["create"]'
HB_REC_CREATE="$(hb "$V" create)"
row "G2-2: recovery arm, the heartbeat planned as a create refuses, naming it" RED "$HB_REC_CREATE" none "$A0" '1 out-of-scope change(s): betteruptime_heartbeat.bastion ["create"]'
HB_UPDATE="$(hb "$R" update)"
row "G2-3: replace arm, the heartbeat planned as an update refuses, naming it" RED "$HB_UPDATE" "$PIN" "$A1" '1 out-of-scope change(s): betteruptime_heartbeat.bastion ["update"]'
HB_REC_UPDATE="$(hb "$V" update)"
row "G2-3: recovery arm, the heartbeat planned as an update refuses, naming it" RED "$HB_REC_UPDATE" none "$A0" '1 out-of-scope change(s): betteruptime_heartbeat.bastion ["update"]'
row "G2 harness: replace arm, the heartbeat absent from the plan (the pre-merge shape) passes" PASS "$(mk "$R" "$DROP"' drop("betteruptime_heartbeat.bastion")')" "$PIN" "$A1"
row "G2 harness: recovery arm, the heartbeat absent from the plan (the pre-merge shape) passes" PASS "$(mk "$V" "$DROP"' drop("betteruptime_heartbeat.bastion")')" none "$A0"
echo "Q-R1 / Q-R2: the live binding (apply_to) and the attachment's before, on both arms"
ATT='"hcloud_firewall_attachment.bastion"'; FW='"hcloud_firewall.bastion"'
# live <base> <apply_to-jq>: the firewall's live binding in a no-op plan (before and after agree).
live() { mk "$1" "$SET"' set('"$FW"'; .change.before.apply_to = '"$2"' | .change.after.apply_to = '"$2"')'; }
row "live: replace arm, nothing bound (a partial replace never re-bound it) passes" PASS "$(live "$R" '[]')" "$PIN" "$A1"
row "live: replace arm, the pin with label_selector null passes" PASS "$(live "$R" '[{label_selector: null, server: '"$PIN"'}]')" "$PIN" "$A1"
row "live (j6): replace arm, nothing bound and before.server_ids a dead old id passes" PASS \
  "$(mk "$(live "$R" '[]')" "$SET"' set('"$ATT"'; .change.before.server_ids = [50000000])')" "$PIN" "$A1"
row "live: replace arm, before.server_ids state U live (a dead id and the pin) passes" PASS \
  "$(mk "$R" "$SET"' set('"$ATT"'; .change.before.server_ids = [50000000, '"$PIN"'])')" "$PIN" "$A1"
LIVE_OTHER="$(mk "$(live "$R" '[{label_selector: "", server: '"$OTHER"'}]')" "$SET"' set('"$ATT"'; .change.before.server_ids = ['"$OTHER"'])')"
row "live: replace arm, bound to another server refuses" RED "$LIVE_OTHER" "$PIN" "$A1" "LIVE BINDING: hcloud_firewall.bastion"
LIVE_TWO="$(live "$R" '[{label_selector: "", server: '"$PIN"'}, {label_selector: "", server: '"$OTHER"'}]')"
row "live: replace arm, bound to the pin AND another server refuses" RED "$LIVE_TWO" "$PIN" "$A1" "LIVE BINDING: hcloud_firewall.bastion"
row "live: replace arm, the pin second of two refuses" RED \
  "$(live "$R" '[{label_selector: "", server: '"$OTHER"'}, {label_selector: "", server: '"$PIN"'}]')" "$PIN" "$A1" "LIVE BINDING: hcloud_firewall.bastion"
row "live: replace arm, bound by a label selector (server 0) refuses" RED "$(live "$R" '[{label_selector: "role=web", server: 0}]')" "$PIN" "$A1" "LIVE BINDING: hcloud_firewall.bastion"
LIVE_PIN_LABEL="$(live "$R" '[{label_selector: "role=web", server: '"$PIN"'}]')"
row "live: replace arm, the pin WITH a label selector refuses" RED "$LIVE_PIN_LABEL" "$PIN" "$A1" "LIVE BINDING: hcloud_firewall.bastion"
LIVE_STRING="$(live "$R" '[{label_selector: "", server: "'"$PIN"'"}]')"
row "live: replace arm, a server id that is a string is malformed and refuses" RED "$LIVE_STRING" "$PIN" "$A1" "LIVE BINDING: hcloud_firewall.bastion"
LIVE_NO_LABEL="$(live "$R" '[{server: '"$PIN"'}]')"
row "live: replace arm, an entry with no label_selector key is malformed and refuses" RED "$LIVE_NO_LABEL" "$PIN" "$A1" "LIVE BINDING: hcloud_firewall.bastion"
row "live: replace arm, an entry with a third key is malformed and refuses" RED \
  "$(live "$R" '[{label_selector: "", server: '"$PIN"', applied_to_resources: []}]')" "$PIN" "$A1" "LIVE BINDING: hcloud_firewall.bastion"
row "live: replace arm, an entry that is not an object refuses" RED "$(live "$R" '['"$PIN"']')" "$PIN" "$A1" "LIVE BINDING: hcloud_firewall.bastion"
row "live: replace arm, an object instead of an array refuses" RED "$(live "$R" '{label_selector: "", server: '"$PIN"'}')" "$PIN" "$A1" "LIVE BINDING: hcloud_firewall.bastion"
LIVE_UNKNOWN="$(mk "$R" "$SET"' set('"$FW"'; .change.after_unknown.apply_to = true)')"
row "live: replace arm, apply_to unknown at plan time refuses" RED "$LIVE_UNKNOWN" "$PIN" "$A1" "LIVE BINDING: hcloud_firewall.bastion"
row "live: replace arm, one unknown leaf under apply_to refuses" RED \
  "$(mk "$R" "$SET"' set('"$FW"'; .change.after_unknown.apply_to = [{server: true}])')" "$PIN" "$A1" "LIVE BINDING: hcloud_firewall.bastion"
row "live: replace arm, a missing apply_to key refuses" RED "$(mk "$R" "$SET"' set('"$FW"'; .change.after |= del(.apply_to))')" "$PIN" "$A1" "LIVE BINDING: hcloud_firewall.bastion"
LIVE_NULL="$(live "$R" 'null')"
row "live: replace arm, apply_to null refuses" RED "$LIVE_NULL" "$PIN" "$A1" "LIVE BINDING: hcloud_firewall.bastion"
CFG='def cfg($a; f): .configuration.root_module.resources |= map(if .address == $a then f else . end);'
LIVE_CFG="$(mk "$R" "$CFG"' cfg('"$FW"'; .expressions.apply_to = [{server: {references: ["hcloud_server.bastion.id", "hcloud_server.bastion"]}}])')"
row "live: the firewall's configuration sets apply_to" RED "$LIVE_CFG" "$PIN" "$A1" "LIVE BINDING: hcloud_firewall.bastion"
LIVE_NO_CFG="$(mk "$R" '.configuration.root_module.resources |= map(select(.address != '"$FW"'))')"
row "live: the firewall has no configuration entry (unreadable)" RED "$LIVE_NO_CFG" "$PIN" "$A1" "LIVE BINDING: hcloud_firewall.bastion"
row "live: recovery arm, the firewall's configuration sets apply_to" RED \
  "$(mk "$V" "$CFG"' cfg('"$FW"'; .expressions.apply_to = [{server: {constant_value: '"$PIN"'}}])')" none "$A0" "LIVE BINDING: hcloud_firewall.bastion"
LIVE_REC_OLD="$(live "$V" '[{label_selector: "", server: '"$PIN"'}]')"
row "live: recovery arm, still bound to a server refuses (nothing may be bound)" RED "$LIVE_REC_OLD" none "$A0" "LIVE BINDING: hcloud_firewall.bastion"
LIVE_REC_OTHER="$(live "$V" '[{label_selector: "", server: '"$OTHER"'}]')"
row "live: recovery arm, bound to another server refuses (it would lose the deny-all)" RED "$LIVE_REC_OTHER" none "$A0" "LIVE BINDING: hcloud_firewall.bastion"
LIVE_REC_NONE="$(live "$V" '[{label_selector: "", server: "none"}]')"
row "live: recovery arm, a server equal to the pin literal none refuses" RED "$LIVE_REC_NONE" none "$A0" "LIVE BINDING: hcloud_firewall.bastion"
row "live: recovery arm, bound by a label selector refuses" RED "$(live "$V" '[{label_selector: "role=web", server: 0}]')" none "$A0" "LIVE BINDING: hcloud_firewall.bastion"
row "live: recovery arm, apply_to missing refuses" RED "$(mk "$V" "$SET"' set('"$FW"'; .change.after |= del(.apply_to))')" none "$A0" "LIVE BINDING: hcloud_firewall.bastion"
row "before: replace arm, the values of before.server_ids do not gate (another server's id, live binding the pin) passes" PASS \
  "$(mk "$R" "$SET"' set('"$ATT"'; .change.before.server_ids = ['"$OTHER"'])')" "$PIN" "$A1"
row "Q-R2: replace arm, before.server_ids [] passes" PASS "$(mk "$R" "$SET"' set('"$ATT"'; .change.before.server_ids = [])')" "$PIN" "$A1"
row "Q-R2: replace arm, before.server_ids null passes" PASS "$(mk "$R" "$SET"' set('"$ATT"'; .change.before.server_ids = null)')" "$PIN" "$A1"
row "Q-R2: replace arm, the attachment is a bare create (before null)" PASS \
  "$(mk "$R" "$SET"' set('"$ATT"'; .change.actions = ["create"] | .change.before = null)')" "$PIN" "$A1"
row "Q-R1: replace arm, before.label_selectors null passes (empty, like [])" PASS \
  "$(mk "$R" "$SET"' set('"$ATT"'; .change.before.label_selectors = null)')" "$PIN" "$A1"
row "Q-R1: recovery arm, before.server_ids [] passes" PASS "$(mk "$V" "$SET"' set('"$ATT"'; .change.before.server_ids = [])')" none "$A0"
row "Q-R1: recovery arm, before.server_ids null passes" PASS "$(mk "$V" "$SET"' set('"$ATT"'; .change.before.server_ids = null)')" none "$A0"
ATT_REC_NONE="$(mk "$V" "$SET"' set('"$ATT"'; .change.before.server_ids = ["none"])')"
row "before: recovery arm, before.server_ids [\"none\"] is not a canonical id" RED "$ATT_REC_NONE" none "$A0" "ATTACHMENT BEFORE UNREADABLE"
ATT_STR_ID="$(mk "$R" "$SET"' set('"$ATT"'; .change.before.server_ids = ["'"$PIN"'"])')"
row "before: replace arm, a string id in before.server_ids is unreadable" RED "$ATT_STR_ID" "$PIN" "$A1" "ATTACHMENT BEFORE UNREADABLE"
row "before: replace arm, a null id in before.server_ids is unreadable" RED \
  "$(mk "$R" "$SET"' set('"$ATT"'; .change.before.server_ids = [null])')" "$PIN" "$A1" "ATTACHMENT BEFORE UNREADABLE"
row "before: replace arm, a fractional id second in before.server_ids is unreadable" RED \
  "$(mk "$R" "$SET"' set('"$ATT"'; .change.before.server_ids = ['"$PIN"', 1.5])')" "$PIN" "$A1" "ATTACHMENT BEFORE UNREADABLE"
ATT_NEG_ID="$(mk "$R" "$SET"' set('"$ATT"'; .change.before.server_ids = [-1])')"
row "before: replace arm, a negative id in before.server_ids is unreadable" RED "$ATT_NEG_ID" "$PIN" "$A1" "ATTACHMENT BEFORE UNREADABLE"
ATT_REP_LABELS="$(mk "$R" "$SET"' set('"$ATT"'; .change.before.label_selectors = [{selector: "role=web"}])')"
row "Q-R1: replace arm, before.label_selectors non-empty refuses" RED "$ATT_REP_LABELS" "$PIN" "$A1" "ATTACHMENT BEFORE LABEL BINDING"
ATT_REC_LABELS="$(mk "$V" "$SET"' set('"$ATT"'; .change.before.label_selectors = [{selector: "role=web"}])')"
row "Q-R1: recovery arm, before.label_selectors non-empty refuses" RED "$ATT_REC_LABELS" none "$A0" "ATTACHMENT BEFORE LABEL BINDING"
ATT_NO_SIDS="$(mk "$R" "$SET"' set('"$ATT"'; .change.before |= del(.server_ids))')"
row "Q-R1: replace arm, before lacks server_ids (unreadable, never empty)" RED "$ATT_NO_SIDS" "$PIN" "$A1" "ATTACHMENT BEFORE UNREADABLE"
row "Q-R1: recovery arm, before lacks label_selectors" RED \
  "$(mk "$V" "$SET"' set('"$ATT"'; .change.before |= del(.label_selectors))')" none "$A0" "ATTACHMENT BEFORE UNREADABLE"
row "Q-R1: replace arm, an update with no before object" RED \
  "$(mk "$R" "$SET"' set('"$ATT"'; .change.before = null)')" "$PIN" "$A1" "ATTACHMENT BEFORE UNREADABLE"
row "Q-R1: recovery arm, an update with no before object" RED \
  "$(mk "$V" "$SET"' set('"$ATT"'; .change.before = null)')" none "$A0" "ATTACHMENT BEFORE UNREADABLE"
row "Q-R1: replace arm, before.server_ids a string" RED \
  "$(mk "$R" "$SET"' set('"$ATT"'; .change.before.server_ids = "'"$PIN"'")')" "$PIN" "$A1" "ATTACHMENT BEFORE UNREADABLE"
row "Q-R1: recovery arm, before.label_selectors an object" RED \
  "$(mk "$V" "$SET"' set('"$ATT"'; .change.before.label_selectors = {})')" none "$A0" "ATTACHMENT BEFORE UNREADABLE"
ATT_CREATE_BEFORE="$(mk "$R" "$SET"' set('"$ATT"'; .change.actions = ["create"])')"
row "Q-R2: replace arm, an attachment create that carries a before" RED "$ATT_CREATE_BEFORE" "$PIN" "$A1" "ATTACHMENT BEFORE UNREADABLE"
# The attachment's before.firewall_id, when present, is hcloud_firewall.bastion's id (string-compared).
row "Q-R1: replace arm, before.firewall_id the firewall's id as a string passes" PASS \
  "$(mk "$R" "$SET"' set('"$ATT"'; .change.before.firewall_id = "9001")')" "$PIN" "$A1"
row "Q-R1: replace arm, an update whose before has no firewall_id passes" PASS \
  "$(mk "$R" "$SET"' set('"$ATT"'; .change.before |= del(.firewall_id))')" "$PIN" "$A1"
row "Q-R1: recovery arm, before.firewall_id the firewall's id passes" PASS "$V" none "$A0"
ATT_REP_FW="$(mk "$R" "$SET"' set('"$ATT"'; .change.before.firewall_id = 12345)')"
row "Q-R1: replace arm, before.firewall_id another firewall refuses" RED "$ATT_REP_FW" "$PIN" "$A1" "ATTACHMENT BEFORE FIREWALL"
row "Q-R1: recovery arm, before.firewall_id another firewall refuses" RED \
  "$(mk "$V" "$SET"' set('"$ATT"'; .change.before.firewall_id = 12345)')" none "$A0" "ATTACHMENT BEFORE FIREWALL"
row "Q-R1: replace arm, before.firewall_id present but the firewall's id unknown refuses" RED \
  "$(mk "$R" "$SET"' set("hcloud_firewall.bastion"; .change.after |= del(.id))')" "$PIN" "$A1" "ATTACHMENT BEFORE FIREWALL"
echo "B5 / B6: arms the first battery did not pin"
KEY_TWICE="$(mk "$R" "$ADD add({address: \"tls_private_key.bastion_host_ssh\", type: \"tls_private_key\", deposed: \"00000001\", change: {actions: [\"delete\",\"create\"], before: {algorithm: \"ED25519\"}, after: {algorithm: \"ED25519\"}, after_unknown: {}}})")"
row "B5: a second host-key entry (deposed-shaped delete-and-create) refuses: listed exactly once" RED "$KEY_TWICE" "$PIN" "$A1" "is not in the plan exactly once"
ATT_KNOWN_OLD="$(mk "$R" "$SET"' set('"$ATT"'; .change.after.server_ids = ['"$PIN"'] | .change.after_unknown.server_ids = [true])')"
row "B6: after.server_ids [old id] with after_unknown [true] is not re-bound" RED "$ATT_KNOWN_OLD" "$PIN" "$A1" "ATTACHMENT NOT RE-BOUND"
row "B6: a 13-digit pin is malformed (the id is at most 12 digits)" RED "$R" 1234567890123 "$A1" "pin argument malformed"
API_ID_STRING="$(mk "$A1" '.servers[0].id = "'"$PIN"'"')"
row "B6: the API id is a numeric STRING, not a number" RED "$R" "$PIN" "$API_ID_STRING" "API ID NOT NUMERIC"
BEFORE_ID_JUNK="$(mk "$R" "$SET"' set("hcloud_server.bastion"; .change.before.id = "RAW-ID-MARK\n'"$PIN"'")')"
row "a before.id that is not digits refuses and is printed as <non-numeric>" RED "$BEFORE_ID_JUNK" "$PIN" "$A1" "before.id=<non-numeric>"
row "an API id that is not digits is printed as <non-numeric>" RED "$R" "$PIN" "$(mk "$A1" '.servers += [.servers[0] | .id = "RAW-ID-MARK"]')" "<non-numeric>"
cases=$((cases + 1))
if [[ -s "$ALL_OUT" ]] && ! grep -qF RAW-ID-MARK "$ALL_OUT"; then pass "no raw before.id or API id appears in any gate output so far"; else fail "a raw before.id or API id appears in gate output (or nothing was captured)"; fi
row "a listed address absent from the plan (the host key)" RED "$(mk "$R" "$DROP"' drop("tls_private_key.bastion_host_ssh")')" "$PIN" "$A1" "is not in the plan"
row "the recovery arm with the NIC delete-and-create" RED "$(mk "$V" "$SET"' set("hcloud_server_network.bastion"; .change.actions = ["delete","create"] | .change.before = {server_id: 1, ip: "10.0.1.70"})')" none "$A0" "ACTION NOT ALLOWED: hcloud_server_network.bastion"
echo "R3b behaviour rows (one per shared check, each RED with the common message)"
row "shared: an existing (no-op) firewall that carries a rule" RED \
  "$(mk "$R" "$SET"' set("hcloud_firewall.bastion"; .change.after.rule = [{direction: "in", protocol: "icmp", source_ips: ["0.0.0.0/0"]}])')" "$PIN" "$A1" "FIREWALL CONTENT:"
row "shared: the firewall's rule set is unreadable (no rule key)" RED "$(mk "$R" "$SET"' set("hcloud_firewall.bastion"; .change.after |= del(.rule))')" "$PIN" "$A1" "FIREWALL CONTENT UNREADABLE"
row "shared: the server's firewall_ids set only in configuration" RED \
  "$(mk "$R" '.configuration.root_module.resources |= map(if .address == "hcloud_server.bastion" then .expressions.firewall_ids = {references: ["hcloud_firewall.bastion.id", "hcloud_firewall.bastion"]} else . end)')" "$PIN" "$A1" "firewall_ids inline"
row "shared: the attachment's label_selectors unknown at plan time" RED \
  "$(mk "$R" "$SET"' set("hcloud_firewall_attachment.bastion"; .change.after_unknown.label_selectors = true)')" "$PIN" "$A1" "LABEL BINDING: hcloud_firewall_attachment.bastion"
row "shared: the plan has no configuration block (live binding unreadable)" RED "$(mk "$R" 'del(.configuration)')" "$PIN" "$A1" "LIVE BINDING: hcloud_firewall.bastion"
row "shared: the attachment has no configuration entry (binding unreadable)" RED \
  "$(mk "$R" '.configuration.root_module.resources |= map(select(.address != '"$ATT"'))')" "$PIN" "$A1" "$ATT_UNBOUND"

# The allow-set (one list, shared with the -target parity test). The gate takes no override, so a bad
# or wider list is tested through a copy of the gate sourced from a scratch directory.
# scratch_gate <dir> [gate-file] [common-file]: the gate, the shared checks, and the preamble.
scratch_gate() {
  mkdir -p "$1"
  cp "${2:-$GATE}" "$1/bastion-host-replace-gate.sh"
  cp "${3:-$COMMON}" "$1/bastion-gate-common.sh"
  cp "$ROOT/tests/scripts/lib/plan-gate-preamble.sh" "$1/"
}
# scratch_run <dir> <plan> <pin> <api>: sources <dir>'s gate in a subshell and runs it -> out, rc
scratch_run() { out="$(source "$1/bastion-host-replace-gate.sh" && bastion_host_replace_gate "$2" "$3" "$4" 2>&1)"; rc=$?; printf '%s\n' "$out" >> "$ALL_OUT"; }
scratch_row() { # <label> <want-rc> <substring> <dir> <plan> <pin> <api>
  cases=$((cases + 1))
  if [[ "$GATE_PRESENT" != 1 ]]; then fail "$1 (gate absent)"; return; fi
  scratch_run "$4" "$5" "$6" "$7"
  if [[ "$rc" -eq "$2" && "$out" == *"$3"* ]]; then pass "$1"; else fail "$1 (rc=$rc)" "$out"; fi
}
echo "Allow-set rows"
[[ "$GATE_PRESENT" == 1 ]] && scratch_gate "$WORK/nolist"
scratch_row "20b: a missing bastion-resources list aborts" 1 "(bastion-resources) is missing or empty" "$WORK/nolist" "$R" "$PIN" "$A1"
if [[ "$GATE_PRESENT" == 1 ]]; then
  scratch_gate "$WORK/shortlist"
  awk '$0 != "hcloud_server_network.bastion"' "$ROOT/tests/scripts/lib/bastion-resources.txt" > "$WORK/shortlist/bastion-resources.txt"
fi
scratch_row "20: a list missing an address the gate grades aborts" 1 "does not list hcloud_server_network.bastion" "$WORK/shortlist" "$R" "$PIN" "$A1"
if [[ "$GATE_PRESENT" == 1 ]]; then
  scratch_gate "$WORK/widelist"
  { cat "$ROOT/tests/scripts/lib/bastion-resources.txt"; echo "hcloud_rdns.bastion"; } > "$WORK/widelist/bastion-resources.txt"
fi
NEW_MEMBER_UPDATE="$(mk "$R" "$ADD add({address: \"hcloud_rdns.bastion\", type: \"hcloud_rdns\", change: {actions: [\"update\"], before: {}, after: {}, after_unknown: {}}})")"
NEW_MEMBER_NOOP="$(mk "$R" "$ADD add({address: \"hcloud_rdns.bastion\", type: \"hcloud_rdns\", change: {actions: [\"no-op\"], before: {}, after: {}, after_unknown: {}}})")"
scratch_row "a NEW list member planned update is RED (no-op-only by default)" 1 "ACTION NOT ALLOWED: hcloud_rdns.bastion" "$WORK/widelist" "$NEW_MEMBER_UPDATE" "$PIN" "$A1"
scratch_row "a NEW list member planned no-op passes (control)" 0 "PASS" "$WORK/widelist" "$NEW_MEMBER_NOOP" "$PIN" "$A1"
cases=$((cases + 1))
if [[ "$GATE_PRESENT" == 1 && "$(BASTION_RESOURCES_FILE="$WORK/shortlist/bastion-resources.txt" "$GATE_FN" "$R" "$PIN" "$A1" >/dev/null 2>&1; echo $?)" -eq 0 ]]; then
  pass "BASTION_RESOURCES_FILE in the environment does not redirect the gate"
else
  fail "BASTION_RESOURCES_FILE in the environment does not redirect the gate"
fi

# ── The identity function the gate runs on the saved read (the TOCTOU step does not call it) ──
echo "identity (bastion_replace_identity <pin> <doc> <before-id>)"
irow() { # <label> <want-rc> <substring> <pin> <doc> <before>
  local o r=0
  cases=$((cases + 1))
  o="$(bastion_replace_identity "$4" "$5" "$6" 2>&1)" || r=$?
  printf '%s\n' "$o" >> "$ALL_OUT"
  if [[ "$r" -eq "$2" && "$o" == *"$3"* ]]; then pass "$1"; else fail "$1 (rc=$r)" "$o"; fi
}
irow "identity holds: one soleur-bastion, role bastion, id = pin = before.id" 0 "" "$PIN" "$A1" "$PIN"
irow "identity holds on the recovery arm: none, zero servers, no before" 0 "" none "$A0" none
irow "a re-read whose id changed refuses" 1 "IDENTITY MISMATCH" "$PIN" "$(mk "$A1" ".servers[0].id = $OTHER")" "$PIN"
irow "a re-read whose server is now gone refuses" 1 "IDENTITY MISMATCH" "$PIN" "$A0" "$PIN"
irow "a re-read with a second server refuses" 1 "refusing to guess" "$PIN" "$(mk "$A1" '.servers += [.servers[0] | .id = '"$OTHER"']')" "$PIN"
irow "a re-read whose role changed refuses" 1 "API ROLE MISMATCH" "$PIN" "$(mk "$A1" '.servers[0].labels.role = "x"')" "$PIN"
irow "a re-read that is unreadable refuses (never zero)" 1 "HETZNER DOCUMENT UNREADABLE" none "$WORK/api-garbage.json" none
irow "a recovery re-read that now shows a server refuses" 1 "#13117" none "$A1" none

# ── The next-dispatch line the always-run summary prints ──────────────────────────────────────
echo "next dispatch (bastion_replace_next_dispatch <pre-ids> <doc|-> <state-server: 0|1|unread>)"
nrow() { # <label> <substring> <pre> <doc> <state> [forbidden-substring]
  local o r=0
  cases=$((cases + 1))
  o="$(bastion_replace_next_dispatch "$3" "$4" "$5" 2>&1)" || r=$?
  if [[ "$r" -eq 0 && "$o" == *"$2"* && ( -z "${6:-}" || "$o" != *"$6"* ) ]]; then pass "$1"; else fail "$1 (rc=$r)" "$o"; fi
}
nrow "no server anywhere: the line pins none" "expected_bastion_server_id=none" "$PIN" "$A0" 0
nrow "only a new id exists: the line pins the new id" "expected_bastion_server_id=${OTHER}" "$PIN" "$(mk "$A1" ".servers[0].id = $OTHER")" 1
nrow "only the pre-apply id exists: the line keeps the same pin" "expected_bastion_server_id=${PIN}" "$PIN" "$A1" 1
nrow "the API read failed: unread, no line to copy" "next dispatch: unread (API read failed); no line to copy" "$PIN" - 1 "gh workflow run"
nrow "two servers: no line to copy" "no line to copy" "$PIN" "$(mk "$A1" '.servers += [.servers[0] | .id = '"$OTHER"']')" 1 "gh workflow run"
nrow "the API shows none but state holds the server: no line to copy" "no line to copy" "$PIN" "$A0" 1 "gh workflow run"
nrow "the API shows a server but state holds none: no line to copy (#13117)" "#13117" "$PIN" "$A1" 0 "gh workflow run"
nrow "the same for a new id: no line to copy" "no line to copy" "$PIN" "$(mk "$A1" ".servers[0].id = $OTHER")" 0 "gh workflow run"
nrow "the state read failed: no next dispatch" "post-failure state read FAILED; no next dispatch" "$PIN" "$A1" unread "gh workflow run"
nrow "the line names the route and its confirm token" "-f apply_target=bastion-host-replace -f confirm=REPLACE-bastion" "$PIN" "$A1" 1
nrow "a non-numeric API id is never printed into a line" "no line to copy" "$PIN" "$(mk "$A1" '.servers[0].id = "1;rm"')" 1 "gh workflow run"

# ── R10 (#12867 J-a): a replace never mints a host key, recovery included ───────────────────────────────────────
echo "R10: the host key is never deleted or created on this route"
# Enforced by the per-address table's host-key row (exactly no-op on both arms; CTO 2026-12-08, D1).
R10_MSG="The host key is exactly no-op on this route"
KEY_SET="$SET"' set("tls_private_key.bastion_host_ssh"; '
R10_REC_CREATE="$(mk "$V" "$KEY_SET"'.change.actions = ["create"] | .change.before = null)')"
row "R10-1: recovery (pin none) whose plan creates the host key refuses" RED "$R10_REC_CREATE" none "$A0" "$R10_MSG"
row "R10-2: recovery whose plan replaces the host key refuses" RED "$(mk "$V" "$KEY_SET"'.change.actions = ["delete","create"])')" none "$A0" "$R10_MSG"
row "R10-3: replace arm, the host key create-before-destroy refuses" RED "$(mk "$R" "$KEY_SET"'.change.actions = ["create","delete"])')" "$PIN" "$A1" "$R10_MSG"
row "R10-5: replace arm, the host key deleted refuses" RED "$(mk "$R" "$KEY_SET"'.change.actions = ["delete"])')" "$PIN" "$A1" "$R10_MSG"

# ── DR-1 (#12867 J-a): bastion_replace_jump_refusal on the verdict (the verdict itself: test-jump-holder-gate.sh) ──
echo "DR-1: the replace refuses while the bastion holds the jump"
DR1_CALLS="$WORK/dr1-verdict-calls"
# drow <label> <want-rc> <substring> <pin> <stubbed verdict word, or EMPTY> <want verdict calls>
drow() {
  local out rc n
  cases=$((cases + 1))
  : > "$DR1_CALLS"
  out="$(jump_holder_verdict() { echo call >> "$DR1_CALLS"; [[ "$V_WORD" == EMPTY ]] || echo "$V_WORD"; }
         V_WORD="$5" bastion_replace_jump_refusal "$4" "$WORK" 2>&1)"; rc=$?
  n="$(grep -c . "$DR1_CALLS")"
  if [[ "$rc" -eq "$2" && "$out" == *"$3"* && "$n" == "$6" ]]; then pass "$1"; else fail "$1 (want rc=$2 naming '$3' with $6 verdict call(s); rc=$rc calls=$n)" "$out"; fi
}
drow "DR1-1: a pinned replace passes on the verdict clear" 0 "PASS" "$PIN" clear 1
drow "DR1-2: a pinned replace refuses on bastion-committed" 1 "ABORT — bastion-committed" "$PIN" bastion-committed 1
drow "DR1-3: a pinned replace refuses on bastion-live" 1 "ABORT — bastion-live" "$PIN" bastion-live 1
drow "DR1-4: a pinned replace refuses on live-unreadable" 1 "ABORT — live-unreadable" "$PIN" live-unreadable 1
drow "DR1-5: a pinned replace refuses on an empty verdict" 1 "ABORT — <empty verdict>" "$PIN" EMPTY 1
drow "DR1-6: recovery (pin none) passes WITHOUT consulting the verdict, even when it would be bastion-live" 0 "no live read" none bastion-live 0
drow "DR1-7: a malformed pin refuses without consulting the verdict" 1 "pin argument malformed" "12a" clear 0
drow "DR1-8: a DR-1 refusal ends NOTHING HAS BEEN DESTROYED" 1 "NOTHING HAS BEEN DESTROYED" "$PIN" bastion-live 1

# ── F8 / Guard 4 (#12867 C-a): no replace removes the only live tunnel connector ─────────────────────────────────
# bastion_connector_guard <target> <pin|-> <census-code> <census-body> <bastion-sent-id|none|unread> is pure (no read);
# bastion_connector_guard_live <target> [pin] does the three reads (census, the bastion's server id, its latest sent id)
# and calls it. Keyed on LIVE ids, never on the committed holders.
echo "F8 / Guard 4: no replace removes the only live connector"
declare -F bastion_connector_guard >/dev/null || bastion_connector_guard() { echo "bastion_connector_guard: NOT IMPLEMENTED"; return 99; }
declare -F bastion_connector_guard_live >/dev/null || bastion_connector_guard_live() { echo "bastion_connector_guard_live: NOT IMPLEMENTED"; return 99; }
CG_FN=bastion_connector_guard
# F8-O1: sourcing the library changes no shell option. It sources the census library (which sets -euo pipefail) and
# restores the caller's errexit, nounset and pipefail; a `$(set +o)` capture read errexit as off and disarmed it.
for _o in "-euo pipefail" "-uo pipefail" "+euo pipefail"; do
  cases=$((cases + 1))
  _r="$(bash -c 'set '"$_o"'; b="$-$(shopt -qo pipefail && echo P)"; source "$1" >/dev/null 2>&1; echo "$b ${-}$(shopt -qo pipefail && echo P)"' _ "$GATE" 2>&1)"
  if [[ "${_r%% *}" == "${_r##* }" && -n "${_r%% *}" ]]; then pass "F8-O1 sourcing under 'set $_o' leaves the options as they were ($_r)"
  else fail "F8-O1 sourcing under 'set $_o' changed the caller's options" "$_r"; fi
done
CID_W=11111111-2222-4333-8444-555555555555   # web-2's connector (by elimination)
CID_B=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee   # the bastion's sent id
CID_X=99999999-8888-4777-8666-555555555555   # a third connector
cg_census() { # <client_id>... -> a census body, each id one live entry (two conns); "zero:<id>" is an entry with 0 conns
  local e="" c
  for c in "$@"; do
    if [[ "$c" == zero:* ]]; then e+="${e:+,}{\"id\":\"e-${c#zero:}\",\"conns\":[]}"
    else e+="${e:+,}{\"id\":\"e-$c\",\"run_at\":\"${CG_RUN_AT:-2026-12-09T10:00:00.123456Z}\",\"conns\":[{\"colo_name\":\"hel1\",\"client_id\":\"$c\"},{\"colo_name\":\"hel2\",\"client_id\":\"$c\"}]}"; fi
  done
  printf '{"success":true,"errors":[],"messages":[],"result":[%s]}' "$e"
}
C_W="$(cg_census "$CID_W")"; C_B="$(cg_census "$CID_B")"; C_WB="$(cg_census "$CID_W" "$CID_B")"; C_WX="$(cg_census "$CID_W" "$CID_X")"
C_0="$(cg_census)"; C_WZB="$(cg_census "$CID_W" "zero:$CID_B")"
C_NOID='{"success":true,"result":[{"id":"e1","conns":[{"colo_name":"hel1"}]},{"id":"e2","conns":[{"colo_name":"hel1","client_id":"'"$CID_B"'"}]}]}'
C_NOID1='{"success":true,"result":[{"id":"e1","conns":[{"colo_name":"hel1"}]}]}'
C_WBX="$(cg_census "$CID_W" "$CID_B" "$CID_X")"; C_X1="$(cg_census "$CID_X")"
# The live entries' run_at (2026-12-09T10:00:00Z) as an epoch, and a sent time before and after it.
T_RUN=1796810400; T_BEFORE=$((T_RUN - 3600)); T_AFTER=$((T_RUN + 3600))
# Hand-written census bodies: cg_e <client_id> [run_at] is one live entry (no run_at field without the second argument),
# cg_b <entry>... the answer. Entries that are not well formed are written out where they are used.
cg_e() { printf '{"id":"e-%s"%s,"conns":[{"colo_name":"hel1","client_id":"%s"}]}' "$1" "${2:+,\"run_at\":\"$2\"}" "$1"; }
# cg_p <client_id> [run_at] [n]: the same entry cut off: each of its n (1) conns is marked is_pending_reconnect.
cg_p() { cg_e "$@" | jq -c --argjson n "${3:-1}" '.conns = [range($n) as $i | .conns[0] + {is_pending_reconnect: true}]'; }
# cg_mix <live id> <cut id> [run_at]: one entry with a live conn of the first id, unmarked, and a cut conn of the second.
cg_mix() { cg_e "$1" "${3-}" | jq -c --arg c "$2" '.conns += [{client_id: $c, is_pending_reconnect: true}]'; }
cg_b() { local IFS=,; printf '{"success":true,"errors":[],"messages":[],"result":[%s]}' "$*"; }
RUN_EARLY=2026-12-09T09:00:00.5Z; RUN_AT=2026-12-09T10:00:00.5Z; RUN_LATE=2026-12-09T11:00:00.5Z; RUN_ZERO=0001-01-01T00:00:00Z
E_NOCONNS='{"id":"e-noconns","run_at":"2026-12-09T10:00:00Z"}'; E_NULL='{"id":"e-null","conns":null}'; E_STR='{"id":"e-str","conns":"x"}'
CG_RED_ARGS=()
# cgrow <label> <PASS|RED> <substring> <target> <pin> <code> <body> <bid>
cgrow() {
  local label="$1" want="$2" msg="$3" out rc
  shift 3
  [[ $# -ne 5 ]] || set -- "$@" "${CG_EXP:-1}" -
  cases=$((cases + 1))
  out="$("$CG_FN" "$@" 2>&1)"; rc=$?
  printf '%s\n' "$out" >> "$ALL_OUT"
  [[ "$want" == RED ]] && CG_RED_ARGS+=("$(printf '%q ' "$label" "$want" "$msg" "$@")")
  if [[ "$want" == PASS ]]; then
    if [[ "$rc" -eq 0 && "$out" == *"PASS"* && "$out" != *ABORT* && "$out" == *"$msg"* ]]; then pass "$label"; else fail "$label (want PASS naming '$msg', rc=$rc)" "$out"; fi
  else
    if [[ "$rc" -eq 1 && "$(awk '/ABORT/' <<<"$out")" == *"$msg"* && "$out" == *"NOTHING HAS BEEN DESTROYED"* && "$out" != *PASS* ]]; then pass "$label"; else fail "$label (want ABORT naming '$msg', rc=$rc)" "$out"; fi
  fi
}
# say <label> <text> <substring|!substring>...: the text holds each substring, in this order, and none of the `!` ones. For
# messages whose order matters: a condition must stand before the act it guards.
say() {
  local label="$1" text="$2" rest="$2" s miss=""
  shift 2
  cases=$((cases + 1))
  for s in "$@"; do
    if [[ "$s" == '!'* ]]; then [[ "$text" != *"${s#!}"* ]] || miss+=" [holds: ${s#!}]"
    elif [[ "$rest" == *"$s"* ]]; then rest="${rest#*"$s"}"
    else miss+=" [no, or not in this order: $s]"; fi
  done
  if [[ -z "$miss" ]]; then pass "$label"; else fail "$label$miss" "$text"; fi
}
SOLE="SOLE LIVE CONNECTOR"
IDS_UNREAD="CENSUS UNREADABLE: two or more live entries but fewer than two readable client_ids"
ALL_PENDING="CENSUS UNREADABLE: every listed connector is disconnected"
POFF="power soleur-bastion off"; RB_POFF="bastion-host.md 'Powering the bastion off to pass the guard'"
cgrow "F8-1 must-PASS today's shape: web-2 replace, one live connector, no bastion id (the guard is inert)" PASS "inert" web-2 - 200 "$C_W" none
cgrow "F8-2 must-PASS today's shape: bastion replace, one live connector (web-2's), no bastion id" PASS "inert" bastion "$PIN" 200 "$C_W" none
cgrow "F8-3 refuses a web-2 replace when the bastion's id is known but not live and web-2's is the sole live connector" RED "$SOLE" web-2 - 200 "$C_W" "$CID_B"
cgrow "F8-4 refuses on an unreadable census (HTTP 503) [G4 mutation 1]" RED "CENSUS UNREADABLE" web-2 - 503 'upstream' none
cgrow "F8-5 refuses on an unreadable census (success:false), even with the bastion id known" RED "CENSUS UNREADABLE" bastion "$PIN" 200 '{"success":false,"result":null}' "$CID_B"
cgrow "F8-6 passes at zero live connectors, bastion id known [G4 mutation 3]" PASS "0 live" web-2 - 200 "$C_0" "$CID_B"
cgrow "F8-7 passes at zero live connectors, bastion replace, no id" PASS "0 live" bastion "$PIN" 200 "$C_0" none
cgrow "F8-8 passes a recovery (pin none) without judging anything, even on an unreadable census and Sentry read" PASS "recovery" bastion none 000 '' unread
# F8-9 is also the "holders back to one, the bastion still live and sole" case (the former F8-24): cgrow appends `1 -` to a
# five-argument call, so the two rows made the same call.
cgrow "F8-9 the exemption is recovery ONLY: a pinned bastion replace whose connector is the sole live one refuses [G4 mutation 5]" RED "$SOLE" bastion "$PIN" 200 "$C_B" "$CID_B"
cgrow "F8-10 bastion replace with web-2's connector live too passes (not the sole one)" PASS "not the only live" bastion "$PIN" 200 "$C_WB" "$CID_B"
cgrow "F8-11 web-2 replace with the bastion's connector live too passes" PASS "not the only live" web-2 - 200 "$C_WB" "$CID_B"
cgrow "F8-12 web-2 replace when only the bastion's connector is live passes (web-2 holds none), and the line says what it rests on" PASS "(by its sent events the one live connector is the bastion's), so this replace removes none. This rests on sent ids, and one forged event gives the same line: bastion-host.md 'A pass that rests on sent ids'" web-2 - 200 "$C_B" "$CID_B"
cgrow "F8-13 bastion replace, its sent id not live and the live connector started AFTER that send: refuses (a restart's lost send) [ruling C]" RED "IDENTITY STALE" bastion "$PIN" 200 "$C_W" "$CID_B" 1 "$T_BEFORE"
cgrow "F8-14 an unread bastion id at one live connector refuses (web route), naming the cause" RED "BASTION ID UNREAD" web-2 - 200 "$C_W" unread
cgrow "F8-15 an unread bastion id at two live connectors passes: n >= 2 needs no identity read [ruling 1]" PASS "not the only live" bastion "$PIN" 200 "$C_WB" unread
cgrow "F8-16 two live connectors and no bastion id: active, and no target's connector is the sole one" PASS "not the only live" web-2 - 200 "$C_WX" none
cgrow "F8-17 a zero-conn entry carrying the bastion's id is not live: web-2's is the sole one and refuses" RED "$SOLE" web-2 - 200 "$C_WZB" "$CID_B"
r_f818() { cgrow "F8-18 two live entries, one without a readable client_id: they may be one connector, refuses" RED "$IDS_UNREAD" bastion "$PIN" 200 "$C_NOID" "$CID_B"; }
r_f818
r_f818p() { say "F8-18 the refusal offers no power-off: an entry without a full id cannot pass that section's check (V-5)" "$("$CG_FN" bastion "$PIN" 200 "$C_NOID" "$CID_B" 2 - 2>&1)" "$IDS_UNREAD" "take it to the owner" '!power' '!Powering'; }
r_f818p
cgrow "F8-19 a malformed target refuses" RED "argument malformed" web-x - 200 "$C_W" none
cgrow "F8-20 a malformed bastion pin refuses" RED "argument malformed" bastion 12a 200 "$C_W" none
cgrow "F8-21 a malformed bastion id refuses (never read as none)" RED "argument malformed" web-2 - 200 "$C_W" "not-a-uuid"
cgrow "F8-22 the web route's pin must be '-' (a pin there is a mis-wired call)" RED "argument malformed" web-2 "$PIN" 200 "$C_W" none
# The committed holders count (the 6th argument): the inert pass holds only at 1 [ruling B].
# F8-23 is not redundant with F8-1: it is the only cgrow refusal at holders 2, and r_f823 is the only row that kills G4-M2.
cgrow "F8-23 C-b merged (holders 2), one live connector, no bastion id, web-2 replace: refuses [G4 mutation 2]" RED "IDENTITY UNKNOWN" web-2 - 200 "$C_W" none 2 -
r_f823s() { say "F8-23 the refusal waits for the send, then names the bastion rehearsal that can pass (V-4)" "$("$CG_FN" web-2 - 200 "$C_W" none 2 - 2>&1)" "IDENTITY UNKNOWN" "(client_id ${CID_W:0:8}), no bastion id in 72 h" "in 90 days" "_probe, _start and _id warnings, and fix the cause they name" "next daily send" "apply_target=bastion-host-replace, plan_only=true" "off or was created after the live connector started" "each dispatch needs the owner's typed go. Re-dispatch this one once the census shows two connectors" "replace nothing" "'When every route refuses'" '!server_id=none'; }
r_f823s
cgrow "F8-26 zero live, the bastion id unread, web-2 replace: passes (the census page's recovery) [ruling 1]" PASS "0 live" web-2 - 200 "$C_0" unread
cgrow "F8-27 zero live, the bastion id unread, pinned bastion replace: passes [ruling 1]" PASS "0 live" bastion "$PIN" 200 "$C_0" unread
cgrow "F8-28 one live entry without a readable client_id refuses" RED "IDENTITY UNREADABLE" bastion "$PIN" 200 "$C_NOID1" "$CID_B"
cgrow "F8-29 one live connector (the bastion's) and an unread bastion id: refuses" RED "BASTION ID UNREAD" bastion "$PIN" 200 "$C_B" unread
cgrow "F8-30 three live connectors and an unread bastion id: passes [ruling 1]" PASS "not the only live" web-2 - 200 "$C_WBX" unread
cgrow "F8-31 holders 2, one live connector, no bastion id, server state unread, bastion replace: refuses (its own id sends may be lost)" RED "IDENTITY UNKNOWN" bastion "$PIN" 200 "$C_W" none 2 - -
say "F8-31 the refusal shows created and run_at, and names web-2's connector before the power-off" "$("$CG_FN" bastion "$PIN" 200 "$C_W" none 2 - 2>&1)" \
  "IDENTITY UNKNOWN" "no bastion id in 72 h" "created unread" "run_at $T_RUN" "re-dispatch first" "second" "daily send" "only once web-2's connector is confirmed to be the live one" "$RB_POFF" "$POFF" "owner's typed go" '!48 h'
cgrow "F8-32 bastion replace, its sent id not live and the live connector started BEFORE that send: passes [ruling C], and the line says what it rests on" PASS "before its last send), so this replace removes none. This rests on sent ids, and one forged event gives the same line: bastion-host.md 'A pass that rests on sent ids'" bastion "$PIN" 200 "$C_W" "$CID_B" 1 "$T_AFTER"
r_f833() { say "F8-13 the stale refusal names the power-off once 25 h pass without a send, after web-2's connector is confirmed (V-6)" "$("$CG_FN" bastion "$PIN" 200 "$C_W" "$CID_B" 2 "$T_BEFORE" 2>&1)" \
  "IDENTITY STALE" "sent $T_BEFORE" "Wait for the bastion's next send" "No send within 25 h" "only once web-2's connector is confirmed to be the live one" "$RB_POFF" "$POFF" "owner's typed go"; }
r_f833
cgrow "F8-33 bastion replace, its sent id not live and no sent time: refuses (stale unknown) [ruling C]" RED "IDENTITY STALE" bastion "$PIN" 200 "$C_W" "$CID_B" 1 -
# One live connector and no id: only proof that the connector is not the bastion's passes (#13918 limit 1).
cgrow "F8-37 the live connector started one second before the server was created: passes" PASS "started before this server was created" bastion "$PIN" 200 "$C_W" none 2 - $((T_RUN + 1))
r_f838() { cgrow "F8-38 the live connector started in the second the server was created: refuses" RED "IDENTITY UNKNOWN" bastion "$PIN" 200 "$C_W" none 2 - "$T_RUN"; }
r_f838
say "F8-38 a state that did read is never called unread" "$("$CG_FN" bastion "$PIN" 200 "$C_W" none 2 - "$T_RUN" 2>&1)" "created $T_RUN" '!did not read'
r_f840b1() { cgrow "F8-40b the live connector listed twice, one run_at early and one missing: refuses" RED "IDENTITY UNKNOWN" bastion "$PIN" 200 "$(cg_b "$(cg_e "$CID_W" "$RUN_EARLY")" "$(cg_e "$CID_W")")" none 2 - "$T_AFTER"; }
r_f840b2() { cgrow "F8-40b the live connector listed twice, one run_at early and one the zero date: refuses" RED "IDENTITY UNKNOWN" bastion "$PIN" 200 "$(cg_b "$(cg_e "$CID_W" "$RUN_EARLY")" "$(cg_e "$CID_W" "$RUN_ZERO")")" none 2 - "$T_AFTER"; }
r_f840b1; r_f840b2
r_f843() { cgrow "F8-43 an id is known; web-2's id listed twice, started once before and once after that send: the later start counts, refuses" RED "IDENTITY STALE" bastion "$PIN" 200 "$(cg_b "$(cg_e "$CID_W" "$RUN_EARLY")" "$(cg_e "$CID_W" "$RUN_LATE")")" "$CID_B" 2 "$T_RUN"; }
r_f843
# An entry without a conns array: whether it is live is unknown (limit 3).
NOCONNS="CENSUS UNREADABLE: a listed entry has no conns array"
r_f844() { cgrow "F8-44 one live entry, then an entry without conns: refuses" RED "$NOCONNS" bastion "$PIN" 200 "$(cg_b "$(cg_e "$CID_W" "$RUN_AT")" "$E_NOCONNS")" none 2 - "$T_AFTER"; }
r_f844
r_f845() { cgrow "F8-45 no live entry, conns [] and then conns null: refuses (not zero connectors)" RED "$NOCONNS" bastion "$PIN" 200 "$(cg_b '{"id":"e0","conns":[]}' "$E_NULL")" - - - "$T_AFTER"; }
r_f845
cgrow "F8-46 two distinct live connectors and a third entry without conns: passes" PASS "not the only live" bastion "$PIN" 200 "$(cg_b "$(cg_e "$CID_W" "$RUN_AT")" "$(cg_e "$CID_B" "$RUN_AT")" "$E_NOCONNS")" - - - -
r_f846a() { cgrow "F8-46a one live entry and an entry whose conns is an object with a readable client_id: refuses (an object is no list of conns)" RED "$NOCONNS" bastion "$PIN" 200 "$(cg_b "$(cg_e "$CID_W" "$RUN_AT")" "{\"id\":\"e-obj\",\"conns\":{\"a\":{\"client_id\":\"$CID_B\"}}}")" none 2 - "$T_AFTER"; }
r_f846a
r_f846b() { cgrow "F8-46b one id listed twice and an entry whose conns is a string: refuses" RED "$NOCONNS" bastion "$PIN" 200 "$(cg_b "$(cg_e "$CID_W" "$RUN_AT")" "$(cg_e "$CID_W" "$RUN_AT")" "$E_STR")" none 2 - "$T_AFTER"; }
r_f846b
r_f847() { cgrow "F8-47 the live connector started in the second of the bastion's send: refuses (limit 5)" RED "did not start more than 120 s before that send" bastion "$PIN" 200 "$C_W" "$CID_B" 2 "$T_RUN"; }
r_f847
# The sent time is Sentry's receipt time: an old id still in flight across a restart arrives after the new connector's
# start (CTO ruling 2026-12-28), so a start must be more than 120 s before the send.
r_f855() { cgrow "F8-55 the send came 120 s after the live connector's start: refuses" RED "IDENTITY STALE" bastion "$PIN" 200 "$C_W" "$CID_B" 2 $((T_RUN + 120)); }
r_f856() { cgrow "F8-56 the send came 121 s after the live connector's start: passes" PASS "before its last send" bastion "$PIN" 200 "$C_W" "$CID_B" 2 $((T_RUN + 121)); }
r_f857() { cgrow "F8-57 an id is known and the live connector's run_at is missing: refuses" RED "IDENTITY STALE" bastion "$PIN" 200 "$(cg_b "$(cg_e "$CID_W")")" "$CID_B" 2 "$T_AFTER"; }
r_f855; r_f856; r_f857
cgrow "F8-48 a malformed server state refuses" RED "argument malformed" bastion "$PIN" 200 "$C_W" none 2 - running
C_NC="$(cg_b "$(cg_e "$CID_W" "$RUN_AT")" "$E_NOCONNS")"
r_f849off() { cgrow "F8-49 an entry without conns, bastion replace, the server is off: passes (an off server runs no connector)" PASS "is off" bastion "$PIN" 200 "$C_NC" - 2 - off; }
r_f849off
cgrow "F8-49 an entry without conns, bastion replace, the server exists: refuses" RED "$NOCONNS" bastion "$PIN" 200 "$C_NC" - 2 - "$T_AFTER"
say "F8-49 the refusal offers the power-off only after web-2's connector is confirmed" "$("$CG_FN" bastion "$PIN" 200 "$C_NC" - 2 - - 2>&1)" "second" "only once web-2's connector is confirmed to be the live one" "$RB_POFF" "$POFF" "owner"
r_f849id() { say "F8-49 no power-off is offered when the live entry shows no full id (V-5)" "$("$CG_FN" bastion "$PIN" 200 "$(cg_b "$E_NOCONNS" '{"id":"e1","conns":[{"colo_name":"hel1"}]}')" - 2 - - 2>&1)" "$NOCONNS" "take it to the owner" '!power' '!Powering'; }
r_f849id
say "F8-49 nor when no entry is live (V-5)" "$("$CG_FN" bastion "$PIN" 200 "$(cg_b "$E_NOCONNS")" - 2 - - 2>&1)" "$NOCONNS" "take it to the owner" '!power' '!Powering'
cgrow "F8-49w an entry without conns, web-2 replace, state off: refuses (the state is the bastion's, not web-2's)" RED "$NOCONNS" web-2 - 200 "$C_NC" - 2 - off
say "F8-49w the web route's refusal offers no power-off" "$("$CG_FN" web-2 - 200 "$C_NC" - 2 - off 2>&1)" "$NOCONNS" '!power' '!Powering'
r_f850() { cgrow "F8-50 an HTTP failure refuses even when the server is off" RED "CENSUS UNREADABLE" bastion "$PIN" 500 'upstream' - - - off; }
r_f850
o="$("$CG_FN" bastion "$PIN" 200 "$(cg_b "$(cg_e "$CID_W" "$RUN_AT")" "$(cg_e "$CID_B")")" - - - 2>&1)"
say "F8-51 two live connectors, one without run_at: passes, and each start is logged above the verdict" "$o" "run_at ${CID_W:0:8}=$T_RUN ${CID_B:0:8}=unread" "PASS" "not the only live"
say "F8-51 a live entry without a readable client_id is logged as ?" "$("$CG_FN" bastion "$PIN" 200 "$C_NOID1" "$CID_B" 2 - 2>&1)" "run_at ?=unread" "IDENTITY UNREADABLE"
cgrow "F8-52 web-2 replace, one live connector, no id, state off: refuses" RED "IDENTITY UNKNOWN" web-2 - 200 "$C_W" none 2 - off
cgrow "F8-53 bastion replace, its own id is the live one, the server is off: passes (Cloudflare still lists a dead connector)" PASS "is off" bastion "$PIN" 200 "$C_B" "$CID_B" 2 "$T_BEFORE" off
r_f854() { cgrow "F8-54 one live entry holding two client_ids is one connector, not two: refuses" RED "IDENTITY UNREADABLE" bastion "$PIN" 200 "$(cg_b "{\"id\":\"e1\",\"conns\":[{\"client_id\":\"$CID_W\"},{\"client_id\":\"$CID_B\"}]}")" "$CID_B" 2 "$T_AFTER"; }
r_f854
cgrow "F8-34 one live connector with the holders count unread: refuses (argument malformed)" RED "argument malformed" web-2 - 200 "$C_W" none - -
# One connector or two? Two live entries of which one shows no readable client_id (CTO ruling 2026-12-28, was a pass).
for _c in '"client_id":null' '"colo_name":"hel1"' '"client_id":"BBBBBBBB-2222-4333-8444-555555555555"'; do
  cgrow "F8-58 the bastion's connector and a live entry with {$_c}: refuses" RED "$IDS_UNREAD" bastion "$PIN" 200 "$(cg_b "$(cg_e "$CID_B" "$RUN_AT")" "{\"id\":\"e2\",\"conns\":[{$_c}]}")" "$CID_B" 2 "$T_AFTER"
done
cgrow "F8-58 the bastion's connector and an entry with conns [null]: refuses" RED "$IDS_UNREAD" bastion "$PIN" 200 "$(cg_b "$(cg_e "$CID_B" "$RUN_AT")" '{"id":"e2","conns":[null]}')" "$CID_B" 2 "$T_AFTER"
cgrow "F8-59 two readable live connectors and a third entry without a readable client_id: passes" PASS "not the only live" bastion "$PIN" 200 "$(cg_b "$(cg_e "$CID_W")" "$(cg_e "$CID_B")" '{"id":"e3","conns":[{}]}')" - - - -
cgrow "F8-60 one connector or two is unknown, the server is off, bastion replace: passes" PASS "is off" bastion "$PIN" 200 "$C_NOID" - 2 - off
r_f860w() { cgrow "F8-60w the same, web-2 replace: refuses (the state is the bastion's)" RED "$IDS_UNREAD" web-2 - 200 "$C_NOID" - 2 - off; }
r_f860w
# Cloudflare lists a cut connection for several minutes, marked is_pending_reconnect (CTO ruling 2026-12-28).
C_BPW="$(cg_b "$(cg_p "$CID_W" "$RUN_AT")" "$(cg_e "$CID_B" "$RUN_AT")")"; C_PP="$(cg_b "$(cg_p "$CID_W" "$RUN_AT")" "$(cg_p "$CID_B" "$RUN_AT" 4)")"
r_f861() { cgrow "F8-61 web-2's connector was just cut and the bastion's is live: a bastion replace refuses" RED "$SOLE" bastion "$PIN" 200 "$C_BPW" "$CID_B" 2 "$T_AFTER" "$T_AFTER"; }
r_f861w() { cgrow "F8-61w the same, web-2 replace: passes (the one live connector is the bastion's)" PASS "holds no live connector" web-2 - 200 "$C_BPW" "$CID_B" 2 "$T_AFTER"; }
r_f861; r_f861w
r_f862() { cgrow "F8-62 every listed connector is cut: refuses, never zero connectors" RED "$ALL_PENDING" bastion "$PIN" 200 "$C_PP" - 2 - "$T_AFTER"; }
r_f862
say "F8-62 the refusal says to wait, and offers no power-off" "$("$CG_FN" bastion "$PIN" 200 "$C_PP" - 2 - "$T_AFTER" 2>&1)" "live=unknown" "serving=0 pending=2" "Wait 10 minutes" '!power' '!Powering'
cgrow "F8-62 every listed connector is cut, the server is off, bastion replace: passes" PASS "is off" bastion "$PIN" 200 "$C_PP" - 2 - off
cgrow "F8-62w every listed connector is cut, web-2 replace, state off: refuses" RED "$ALL_PENDING" web-2 - 200 "$C_PP" - 2 - off
r_f863() { cgrow "F8-63 one of a connector's four conns is cut: it is live, and with web-2's the replace passes" PASS "not the only live" bastion "$PIN" 200 \
  "$(cg_b "$(cg_p "$CID_W" "$RUN_AT" 4 | jq -c '.conns[1:][].is_pending_reconnect = false')" "$(cg_e "$CID_B" "$RUN_AT")")" - - - -; }
r_f863
r_f864() { cgrow "F8-64 a result that is an object is no census: refuses, never zero connectors" RED "CENSUS UNREADABLE: the tunnel's connections did not read" bastion "$PIN" 200 '{"success":true,"result":{}}' none 2 -; }
r_f864
# A cut conn's id never counts, not even inside an entry that serves (review of #14902, round 1).
r_f865() { cgrow "F8-65 the bastion's id live in two entries, one of which also holds a cut conn with web-2's id: one live connector, refuses" RED "$SOLE" bastion "$PIN" 200 \
  "$(cg_b "$(cg_mix "$CID_B" "$CID_W" "$RUN_AT")" "$(cg_e "$CID_B" "$RUN_AT")")" "$CID_B" 2 "$T_AFTER"; }
r_f866() { cgrow "F8-66 web-2's id live since before the send and listed again, cut, with a later start: refuses" RED "IDENTITY STALE" bastion "$PIN" 200 \
  "$(cg_b "$(cg_e "$CID_W" "$RUN_EARLY")" "$(cg_p "$CID_W" "$RUN_LATE")")" "$CID_B" 2 "$T_RUN"; }
r_f867() { cgrow "F8-67 the bastion's connector was just cut and web-2's is live since before the send: a bastion replace passes" PASS "before its last send" bastion "$PIN" 200 \
  "$(cg_b "$(cg_e "$CID_W" "$RUN_EARLY")" "$(cg_p "$CID_B" "$RUN_AT")")" "$CID_B" 2 "$T_RUN"; }
r_f868() { cgrow "F8-68 a second entry that may list the live connector, with a later start and two ids: its start is unread, refuses" RED "IDENTITY STALE" bastion "$PIN" 200 \
  "$(cg_b "$(cg_e "$CID_W" "$RUN_EARLY")" "$(cg_mix "$CID_W" "$CID_X" "$RUN_LATE")")" "$CID_B" 2 "$T_RUN"; }
r_f865; r_f866; r_f867; r_f868
cgrow "F8-69 every listed entry has an empty conns array: zero connectors, passes" PASS "0 live" bastion "$PIN" 200 "$(cg_census "zero:$CID_B" "zero:$CID_W")" "$CID_B" 2 "$T_AFTER"
say "F8-70 the log counts the conns without a mark" "$("$CG_FN" bastion "$PIN" 200 "$(cg_b "$(cg_mix "$CID_B" "$CID_B" "$RUN_AT")" "$(cg_e "$CID_W" | jq -c '.conns[0].is_pending_reconnect = false')")" - - - - 2>&1)" "serving=2 pending=0 unmarked=1" "PASS"
say "F8-3 the web route's refusal says that the connector may be the bastion's" "$("$CG_FN" web-2 - 200 "$C_W" "$CID_B" 2 - 2>&1)" "$SOLE" "After a bastion restart whose send was lost it is the bastion's" "next daily send" \
  "If the bastion's connector may be running, replace neither host and take it to the owner. Otherwise bring the bastion's connector up first (apply_target=bastion-host-replace"
say "F8-23 the rehearsed bastion replace is run for real only on a PASS that no event can forge" "$("$CG_FN" web-2 - 200 "$C_W" none 2 - 2>&1)" "IDENTITY UNKNOWN" "plan_only=true" \
  "then run the real one, only if the line on which the rehearsal passes says 'is off' or 'started before this server was created'; each dispatch needs the owner's typed go"
say "F8-14 the unread refusal names the two causes that need no fix" "$("$CG_FN" web-2 - 200 "$C_W" unread 2 - 2>&1)" "BASTION ID UNREAD" "cause=sent_after_census and cause=start_after_census need no fix: re-dispatch, and if it repeats take it to the owner"
# The marker line names what was measured, with ids shortened to 8 characters.
cases=$((cases + 1))
o="$("$CG_FN" web-2 - 200 "$C_WB" "$CID_B" 1 - 2>&1)"
if [[ "$o" == *"bastion_connector_guard: target=web-2 live=2 ids=11111111,aaaaaaaa bastion_id=aaaaaaaa expected=1 serving=2 pending=0"* && "$o" != *"$CID_W"* ]]; then
  pass "F8-25 the measurement line: target, live count, 8-character ids, the bastion id, the holders count"
else fail "F8-25 the measurement line" "$o"; fi

# The live wrapper's wiring, with its three reads replaced (the reads' own rows follow).
CG_CALLS="$WORK/cg-calls"
# cglive <label> <want-rc> <substring> <want-calls> <target> [pin] ; env CG_CODE CG_BODY CG_SID CG_SID_RC CG_SENT CG_SENT_RC
# CG_ALSO (a second text the output must hold), CG_NOT (a text it must not hold), CG_STATE (the server state, `-` by default) and CG_CLOCK=1, which logs each clock read as `clock` (the bastion rows).
cglive() {
  local label="$1" wrc="$2" msg="$3" wcalls="$4" out rc calls
  shift 4
  cases=$((cases + 1)); : > "$CG_CALLS"
  out="$(
    _bhrg_cg_census() { echo "census" >> "$CG_CALLS"; printf '%s' "${CG_BODY:-}" > "$1"; echo "${CG_CODE:-200}"; }
    _bhrg_cg_expected() { echo "expected" >> "$CG_CALLS"; echo "${CG_EXPECTED:-1}"; return "${CG_EXPECTED_RC:-0}"; }
    _bhrg_cg_bastion_sid() { echo "sid $*" >> "$CG_CALLS"; if [[ "$1" != bastion && "${CG_SID:-}" == "$PIN" ]]; then echo "$PIN ${CG_BORN:-$T_BEFORE}"; else echo "${CG_SID:-none}"; fi; return "${CG_SID_RC:-0}"; }
    _bhrg_cg_sent_id() { echo "sent $*" >> "$CG_CALLS"; echo "${CG_SENT:-none}"; return "${CG_SENT_RC:-0}"; }
    _bhrg_cg_sent_ever() { echo "ever $*" >> "$CG_CALLS"; echo "${CG_EVER:-none}"; return "${CG_EVER_RC:-0}"; }
    _bhrg_cg_sent_other() { echo "other $*" >> "$CG_CALLS"; echo "${CG_OTHER:-none}"; return "${CG_OTHER_RC:-0}"; }
    _bhrg_cg_server_state() { echo "state $*" >> "$CG_CALLS"; echo "${CG_STATE:--}"; }
    if [[ -n "${CG_CLOCK:-}" ]]; then date() { echo clock >> "$CG_CALLS"; command date "$@"; }; fi
    bastion_connector_guard_live "$@" 2>&1)"; rc=$?
  calls="$(paste -sd'|' "$CG_CALLS")"
  if [[ "$rc" -eq "$wrc" && "$out" == *"$msg"* && "$out" == *"${CG_ALSO:-}"* && ( -z "${CG_NOT:-}" || "$out" != *"${CG_NOT:-}"* ) && "$calls" == "$wcalls" ]]; then pass "$label"; else fail "$label (want rc=$wrc naming '$msg' and '${CG_ALSO:-}', not '${CG_NOT:-}', calls '$wcalls'; rc=$rc calls '$calls')" "$out"; fi
}
cglive "F8-L1 recovery (pin none) reads nothing and passes" 0 "recovery" "" bastion none
CG_BODY="$C_W" CG_SID="$PIN" cglive "F8-L2 web route today: census, the lock, the bastion's server id, its sent id; inert PASS" 0 "inert" "census|expected|sid web-2 -|sent $PIN" web-2 -
CG_BODY="$C_W" CG_SID="$PIN" CG_SENT="$CID_B $T_BEFORE" cglive "F8-L3 web route, the bastion's id known and not live: refuses" 1 "$SOLE" "census|expected|sid web-2 -|sent $PIN" web-2 -
CG_BODY="$C_W" CG_SID=none cglive "F8-L4 no soleur-bastion server: no Sentry read, bastion id none, inert PASS" 0 "inert" "census|expected|sid web-2 -" web-2 -
CG_BODY="$C_W" CG_SID_RC=1 CG_SID=unread cglive "F8-L5 the bastion's server read fails: refuses as an unread id" 1 "BASTION ID UNREAD" "census|expected|sid web-2 -" web-2 -
CG_BODY="$C_W" CG_SID="$PIN" CG_SENT_RC=1 CG_SENT=unread cglive "F8-L6 the Sentry read fails: refuses" 1 "BASTION ID UNREAD" "census|expected|sid web-2 -|sent $PIN" web-2 -
CG_BODY="" CG_CODE=000 CG_SID="$PIN" cglive "F8-L7 the census read fails: refuses, and nothing else is read [ruling 1]" 1 "CENSUS UNREADABLE" "census" bastion "$PIN"
CG_CLOCK=1 CG_BODY="$C_B" CG_SID="$PIN" CG_SENT="$CID_B $T_BEFORE" cglive "F8-L8 bastion route: the pin is the server id read; the bastion's sole connector refuses" 1 "$SOLE" "clock|census|expected|state $PIN|sid bastion $PIN|sent $PIN" bastion "$PIN"
CG_BODY="$C_WB" CG_SID_RC=1 CG_SID=unread cglive "F8-L9 two live connectors: the census only, so a failing Hetzner read blocks nothing [ruling 1]" 0 "not the only live" "census" web-2 -
CG_BODY="$C_0" CG_SID_RC=1 CG_SID=unread cglive "F8-L10 zero live connectors: the census only [ruling 1]" 0 "0 live" "census" web-2 -
CG_BODY="$C_W" CG_EXPECTED_RC=1 CG_EXPECTED="connector_holders_expected: lock absent" cglive "F8-L11 one live connector and the holders lock unreadable: refuses before any other read" 1 "HOLDERS LOCK UNREADABLE" "census|expected" web-2 -
CG_BODY="$C_W" CG_EXPECTED=2 CG_SID="$PIN" cglive "F8-L12 the lock's count reaches the guard: holders 2, no bastion id, web-2 refuses" 1 "IDENTITY UNKNOWN" "census|expected|sid web-2 -|sent $PIN|ever $PIN $CID_W" web-2 -
# (#13918 V-4) web-2's connector is down and the bastion's id sends fail: the live connector is the bastion's when this
# bastion server sent exactly that id within 90 days. A web target only, and only when no id was sent in 72 h.
r_f8l26() { CG_ALSO="sent the live connector's id" CG_BODY="$C_B" CG_EXPECTED=2 CG_SID="$PIN" CG_EVER=seen cglive "F8-L26 web route, no id in 72 h, the bastion sent the live id within 90 days: passes" 0 "holds no live connector" \
  "census|expected|sid web-2 -|sent $PIN|ever $PIN $CID_B|other $PIN $CID_B $T_RUN" web-2 -; }
r_f8l26
r_f8l27() { CG_BODY="$C_B" CG_EXPECTED=2 CG_SID="$PIN" cglive "F8-L27 web route, no id in 72 h and the live id never sent: refuses" 1 "IDENTITY UNKNOWN" "census|expected|sid web-2 -|sent $PIN|ever $PIN $CID_B" web-2 -; }
r_f8l27
r_f8l28() { CG_BODY="$C_B" CG_EXPECTED=2 CG_SID="$PIN" CG_EVER=unread CG_EVER_RC=1 cglive "F8-L28 web route, the 90-day read fails: refuses as an unread id" 1 "BASTION ID UNREAD" "census|expected|sid web-2 -|sent $PIN|ever $PIN $CID_B" web-2 -; }
r_f8l28
r_f8l29() { CG_CLOCK=1 CG_BODY="$C_B" CG_EXPECTED=2 CG_SID="$PIN" CG_EVER=seen cglive "F8-L29 a bastion target with no id in 72 h never asks the 90-day question: refuses as before" 1 "IDENTITY UNKNOWN" "clock|census|expected|state $PIN|sid bastion $PIN|sent $PIN" bastion "$PIN"; }
r_f8l29
r_f8l30() { CG_BODY="$C_X1" CG_EXPECTED=2 CG_SID="$PIN" CG_SENT="$CID_B $T_BEFORE" CG_EVER=seen cglive "F8-L30 web route, another id was sent within 72 h: the 90-day question is not asked, refuses" 1 "$SOLE" "census|expected|sid web-2 -|sent $PIN" web-2 -; }
r_f8l30
CG_BODY="$C_NOID1" CG_EXPECTED=2 CG_SID="$PIN" CG_EVER=seen cglive "F8-L31 web route, the live connector shows no full id: the 90-day question is not asked, refuses" 1 "IDENTITY UNREADABLE" "census|expected|sid web-2 -|sent $PIN" web-2 -
r_f8l32() { CG_BODY="$C_B" CG_EXPECTED=2 CG_SID=none CG_EVER=seen cglive "F8-L32 web route, no soleur-bastion exists: nothing is asked of Sentry, refuses and says so" 1 "no soleur-bastion server exists" "census|expected|sid web-2 -" web-2 -; }
r_f8l32
say "F8-L32 the refusal names the recovery rehearsal and claims no read it did not make" "$("$CG_FN" web-2 - 200 "$C_W" none 2 - absent 2>&1)" "IDENTITY UNKNOWN" "expected_bastion_server_id=none and plan_only=true" "each dispatch needs the owner's typed go" "two connectors" '!72 h' '!90 days' '!daily send'
r_f8l32m() { cgrow "F8-L32 absent is a web target's word only: refuses for a bastion target" RED "argument malformed" bastion "$PIN" 200 "$C_W" none 2 - absent; }
r_f8l32m
CG_BODY="$C_B" CG_EXPECTED=2 CG_SID="$PIN" CG_SENT_RC=1 CG_SENT=unread CG_EVER=seen cglive "F8-L33 web route, the 72 h read fails: the 90-day question is not asked, refuses" 1 "BASTION ID UNREAD" "census|expected|sid web-2 -|sent $PIN" web-2 -


# ── F12 (#14331, CTO ruling 2026-12-31): the events must not contradict each other ─────────────────────────────────
r_f8l34() { CG_ALSO="sent the live connector's id" CG_CLOCK=1 CG_BODY="$C_B" CG_EXPECTED=1 CG_SID="$PIN" CG_SENT="$CID_X $T_AFTER" CG_EVER=seen cglive "F8-L34 bastion route, another id is the latest but this server once sent the live one: refuses" 1 "IDENTITY CONTRADICTED" \
  "clock|census|expected|state $PIN|sid bastion $PIN|sent $PIN|ever $PIN $CID_B" bastion "$PIN"; }
r_f8l35() { CG_CLOCK=1 CG_BODY="$C_W" CG_EXPECTED=2 CG_SID="$PIN" CG_SENT="$CID_B $T_AFTER" CG_EVER=unread CG_EVER_RC=1 cglive "F8-L35 bastion route, the 90-day read fails: refuses as an unread id" 1 "BASTION ID UNREAD" \
  "clock|census|expected|state $PIN|sid bastion $PIN|sent $PIN|ever $PIN $CID_W" bastion "$PIN"; }
r_f8l36() { CG_BODY="$C_B" CG_EXPECTED=1 CG_SID="$PIN" CG_SENT="$CID_B $T_AFTER" CG_OTHER="$CID_X $T_AFTER" cglive "F8-L36 web route, another id was sent after the live connector started: refuses under its own name" 1 "IDENTITY CONTRADICTED" \
  "census|expected|sid web-2 -|sent $PIN|other $PIN $CID_B $T_RUN" web-2 -; }
r_f8l37() { CG_BODY="$C_B" CG_EXPECTED=2 CG_SID="$PIN" CG_SENT="$CID_B $T_AFTER" CG_OTHER=unread CG_OTHER_RC=1 cglive "F8-L37 web route, the contradiction read fails: refuses as an unread id" 1 "BASTION ID UNREAD" \
  "census|expected|sid web-2 -|sent $PIN|other $PIN $CID_B $T_RUN" web-2 -; }
r_f8l38() { CG_BODY="$(cg_b "$(cg_e "$CID_B" "$RUN_LATE")" "$(cg_e "$CID_B" "$RUN_AT")")" CG_EXPECTED=2 CG_SID="$PIN" CG_SENT="$CID_B $T_AFTER" cglive "F8-L38 web route, the live connector listed twice: its EARLIEST start is asked about" 0 "holds no live connector" \
  "census|expected|sid web-2 -|sent $PIN|other $PIN $CID_B $T_RUN" web-2 -; }
cg_f12() { CG_ALSO="$1" CG_EXPECTED="${CG_EXP:-2}" CG_SID="$PIN" CG_SENT="$CID_B $T_AFTER" cglive "$2" 1 "$3" "census|expected|sid web-2 -|sent $PIN" web-2 -; }
r_f8l39() { CG_BODY="$(cg_b "$(cg_e "$CID_B" "$RUN_AT")" "$(cg_e "$CID_B")")" cg_f12 "cause=start_or_created_unread" "F8-L39 web route, one of its starts did not read: refuses, nothing more is asked" "BASTION ID UNREAD"; }
r_f8l40() { CG_BODY="$(cg_b "$(cg_e "$CID_B" "$RUN_LATE")" "$(cg_mix "$CID_B" "$CID_X" "$RUN_EARLY")")" cg_f12 "cause=start_or_created_unread" "F8-L40 web route, another entry may list the live connector: refuses, nothing more is asked" "BASTION ID UNREAD"; }
r_f8l41() { CG_BORN=- CG_BODY="$C_B" cg_f12 "cause=start_or_created_unread" "F8-L41 web route, the server's creation did not read: refuses" "BASTION ID UNREAD"; }
r_f8l42() { CG_EXP=1 CG_BORN=$((T_RUN + 1)) CG_BODY="$C_B" cg_f12 "before the current bastion server was created" "F8-L42 web route, one committed holder, the live connector is older than the bastion server: refuses" "IDENTITY CONTRADICTED"; }
r_f8l43() { CG_BODY="$(cg_b "$(cg_e "$CID_B" 2200-01-01T00:00:00Z)")" cg_f12 "cause=start_after_census" "F8-L43 web route, a start after the census: refuses" "BASTION ID UNREAD"; }
r_f8l45() { CG_NOT="$SOLE" CG_CLOCK=1 CG_STATE=$((T_RUN + 1)) CG_BODY="$C_B" CG_EXPECTED=2 CG_SID="$PIN" CG_SENT="$CID_B $T_AFTER" cglive "F8-L45 bastion route, the live connector is older than the pinned server: refuses, and does not call it the bastion's" 1 "the live connector is not this bastion server's" \
  "clock|census|expected|state $PIN|sid bastion $PIN|sent $PIN" bastion "$PIN"; }
r_f8l44() { CG_BORN=$T_RUN CG_BODY="$C_B" CG_EXPECTED=2 CG_SID="$PIN" CG_SENT="$CID_B $T_AFTER" cglive "F8-L44 web route, started in the second the server was created: not older, passes" 0 "holds no live connector" "census|expected|sid web-2 -|sent $PIN|other $PIN $CID_B $T_RUN" web-2 -; }
# (Review, CTO rulings 2027-01-01) An off server runs no connector, and no event can forge what Hetzner reports.
r_f8l46() { CG_ALSO="off" CG_NOT="BASTION ID UNREAD" CG_BORN=off CG_BODY="$C_B" CG_EXPECTED=1 CG_SID="$PIN" CG_SENT="$CID_B $T_AFTER" cglive "F8-L46 web route, the live id is the bastion's latest but its server is off: refuses, nothing more is asked" 1 "IDENTITY CONTRADICTED" \
  "census|expected|sid web-2 -|sent $PIN" web-2 -; }
r_f8l47() { CG_ALSO="(server $PIN) off" CG_BORN=off CG_BODY="$C_B" CG_EXPECTED=2 CG_SID="$PIN" CG_EVER=seen cglive "F8-L47 the same when only the 90-day read gives the live id to the bastion" 1 "IDENTITY CONTRADICTED" \
  "census|expected|sid web-2 -|sent $PIN|ever $PIN $CID_B" web-2 -; }
r_f8l48() { CG_BORN=off CG_BODY="$C_W" CG_EXPECTED=2 CG_SID="$PIN" CG_SENT="$CID_B $T_AFTER" cglive "F8-L48 web route, the server is off and the live id is not the bastion's: refuses as the sole connector, as before" 1 "$SOLE" \
  "census|expected|sid web-2 -|sent $PIN" web-2 -; }
r_f8l51() { CG_BODY="$(cg_b "$(cg_e "$CID_B" "$RUN_LATE")" "$(cg_p "$CID_B" "$RUN_AT")")" CG_EXPECTED=2 CG_SID="$PIN" CG_SENT="$CID_B $T_AFTER" cglive "F8-L51 web route, the live connector listed again as cut, with an earlier start: the cut entry's start counts" 0 "holds no live connector" \
  "census|expected|sid web-2 -|sent $PIN|other $PIN $CID_B $T_RUN" web-2 -; }
r_f8l54() { CG_ALSO="cause=start_or_created_unread" CG_CLOCK=1 CG_BODY="$C_B" CG_EXPECTED=2 CG_SID="$PIN" CG_SENT="$CID_B $T_AFTER" cglive "F8-L54 bastion route, the server's state did not read: still the sole connector, and the log says why its age was not judged" 1 "$SOLE" \
  "clock|census|expected|state $PIN|sid bastion $PIN|sent $PIN" bastion "$PIN"; }
r_f8l34; r_f8l35; r_f8l36; r_f8l37; r_f8l38; r_f8l39; r_f8l40; r_f8l41; r_f8l42; r_f8l43; r_f8l44; r_f8l45; r_f8l46; r_f8l47; r_f8l48; r_f8l51; r_f8l54

# The census must not be older than the id (#13918 review): a bastion connector that restarts between the two reads sends
# a new id while the census still shows the old one, which would then read as another host's.
# The clock is pinned and both sides of it are tested: a margin added to the comparison, or
# where the clock is read (the stand-in answers `+%s` alone), would reopen the hole.
CG_T0=1800000000
cg_at() { date() { echo clock >> "$CG_CALLS"; [[ "$*" == +%s ]] && echo "$CG_T0"; }; CG_BODY="$C_W" CG_EXPECTED=2 CG_SID="$PIN" CG_SENT="$CID_B $1" cglive "$2" "$3" "$4" "clock|census|expected|state $PIN|sid bastion $PIN|sent $PIN${5:-}" bastion "$PIN"; unset -f date; }
r_f8l13() { cg_at "$CG_T0" "F8-L13 an id sent in the second the census read began is unread: the bastion route refuses" 1 "cause=sent_after_census"; }
r_f8l13
cg_at $((CG_T0 - 1)) "F8-L15 an id sent one second before the census read is judged (PASS)" 0 "before its last send" "|ever $PIN $CID_W"
CG_T0="" cg_at "$T_BEFORE" "F8-L16 an unread clock refuses under its own cause" 1 "cause=clock_unread"
# The same clock on a web target whose live id is the bastion's latest: both sides of the census for its start and for another id.
cg_wat() { date() { echo clock >> "$CG_CALLS"; [[ "$*" == +%s ]] && echo "$CG_T0"; }; CG_BODY="$C_B" CG_EXPECTED=2 CG_SID="$PIN" CG_SENT="$CID_B $T_BEFORE" cglive "$1" "$2" "$3" "clock|census|expected|sid web-2 -|sent $PIN${4:-}" web-2 -; unset -f date; }
r_f8l52() { CG_T0=$T_RUN CG_ALSO="BASTION ID UNREAD" cg_wat "F8-L52 web route, started in the second the census read began: unread, no later send can be told apart" 1 "cause=start_after_census"; }
r_f8l53() { CG_T0=$((T_RUN + 1)) cg_wat "F8-L53 web route, started one second before the census read: judged (PASS)" 0 "holds no live connector" "|other $PIN $CID_B $T_RUN"; }
r_f8l49() { CG_ALSO="BASTION ID UNREAD" CG_OTHER="$CID_X $CG_T0" cg_wat "F8-L49 web route, another id sent in the second the census read began: unread, the census may show the previous connector" 1 "cause=sent_after_census" "|other $PIN $CID_B $T_RUN"; }
r_f8l50() { CG_OTHER="$CID_X $((CG_T0 - 1))" cg_wat "F8-L50 web route, another id sent one second before the census read: refuses as a contradiction" 1 "IDENTITY CONTRADICTED" "|other $PIN $CID_B $T_RUN"; }
CG_T0=1800000000
r_f8l49; r_f8l50; r_f8l52; r_f8l53
cases=$((cases + 1)); : > "$CG_CALLS"
o="$(date() { echo clock >> "$CG_CALLS"; command date "$@"; }; _bhrg_cg_census() { echo census >> "$CG_CALLS"; printf '%s' "$C_WB" > "$1"; echo 200; }
     bastion_connector_guard_live bastion "$PIN" 2>&1)"
if [[ "$(paste -sd'|' "$CG_CALLS")" == "clock|census" && "$o" == *"not the only live"* ]]; then pass "F8-L14 the live form reads the clock before the census (F8-P17: the plan form too)"
else fail "F8-L14 the live form reads the clock before the census (calls: $(paste -sd'|' "$CG_CALLS"))" "$o"; fi

# The pinned server's state (#13918 limits 1 and 3): a bastion target reads it, after the lock and before Sentry.
CG_CLOCK=1 CG_BODY="$C_W" CG_EXPECTED=2 CG_STATE=off cglive "F8-L17 bastion route, one live, the server is off: passes with no Sentry read, and the state is logged" 0 \
  "bastion_connector_guard_live: pinned server $PIN: off" "clock|census|expected|state $PIN" bastion "$PIN"
r_f8l18() { CG_CLOCK=1 CG_BODY="$(cg_census "$CID_B" "$CID_B")" CG_EXPECTED=2 CG_SID="$PIN" CG_SENT="$CID_B $T_BEFORE" cglive "F8-L18 the bastion's id listed twice is one connector: its identity is read and it refuses" 1 \
  "$SOLE" "clock|census|expected|state $PIN|sid bastion $PIN|sent $PIN" bastion "$PIN"; }
r_f8l18
CG_ALSO="pinned server $PIN: created $T_AFTER" CG_CLOCK=1 CG_BODY="$C_W" CG_EXPECTED=2 CG_SID="$PIN" CG_STATE="$T_AFTER" cglive "F8-L19 one live, no id, the server created after the connector started: the state reaches the guard, passes" 0 \
  "started before this server was created" "clock|census|expected|state $PIN|sid bastion $PIN|sent $PIN" bastion "$PIN"
r_f8l21() { CG_CLOCK=1 CG_BODY="$C_NC" CG_EXPECTED=2 CG_STATE=off cglive "F8-L21 an entry without conns, bastion route, the server is off: passes" 0 "is off" "clock|census|expected|state $PIN" bastion "$PIN"; }
r_f8l21
CG_ALSO="pinned server $PIN: unread" CG_CLOCK=1 CG_BODY="$C_NC" CG_EXPECTED=2 cglive "F8-L21 an entry without conns, bastion route, server state unread: refuses, and Sentry is not read" 1 "$NOCONNS" "clock|census|expected|state $PIN" bastion "$PIN"
CG_CLOCK=1 CG_BODY="$C_NC" CG_STATE=off CG_EXPECTED_RC=1 CG_EXPECTED="connector_holders_expected: lock absent" cglive "F8-L22 an entry without conns and the holders lock unreadable: refuses before the state is read" 1 \
  "HOLDERS LOCK UNREADABLE" "clock|census|expected" bastion "$PIN"
CG_BODY="$C_NC" CG_EXPECTED=2 CG_STATE=off cglive "F8-L23 an entry without conns, web route: refuses on the census alone" 1 "$NOCONNS" "census" web-2 -

r_f8l24() { CG_CLOCK=1 CG_BODY="$C_BPW" CG_EXPECTED=2 CG_SID="$PIN" CG_SENT="$CID_B $T_BEFORE" cglive "F8-L24 one live and one cut connector: the identity is read, and the bastion's sole live one refuses" 1 "$SOLE" \
  "clock|census|expected|state $PIN|sid bastion $PIN|sent $PIN" bastion "$PIN"; }
r_f8l24
CG_CLOCK=1 CG_BODY="$C_PP" CG_EXPECTED=2 CG_STATE="$T_AFTER" cglive "F8-L25 every listed connector is cut, bastion route: the lock and the state are read, never an id; refuses" 1 "$ALL_PENDING" "clock|census|expected|state $PIN" bastion "$PIN"

# The reads themselves, against stand-ins for bc_curl / doppler / terraform (no network).
if declare -F _bhrg_cg_sent_id >/dev/null && declare -F _bhrg_cg_census >/dev/null && declare -F _bhrg_cg_bastion_sid >/dev/null; then CG_READS=1; else CG_READS=0; fi
SENTRY_DOC() { # <host_id> <detail> [<host_id> <detail>]... newest first
  local d="" t=20; while [[ $# -ge 2 ]]; do d+="${d:+,}{\"timestamp\":\"2026-12-09T10:${t}:00+00:00\",\"stage\":\"tunnel_connector\",\"host_name\":\"soleur-bastion\",\"host_id\":\"$1\",\"detail\":\"$2\"}"; t=$((t - 1)); shift 2; done
  printf '{"data":[%s]}' "$d"
}
# cgread <label> <want-out> <want-rc> <stub-code> <stub-body> <sid> [url-substring...] ; its stderr stays in $WORK/cg-err, and
# with CG_ERR set it must hold that text.
cgread() {
  local label="$1" wout="$2" wrc="$3" code="$4" body="$5" sid="$6" out rc u ok=1
  shift 6
  cases=$((cases + 1))
  if [[ "$CG_READS" != 1 ]]; then fail "$label (the read helpers are absent)"; return; fi
  : > "$WORK/cg-url"  # an earlier row's URL never satisfies this one
  out="$(bc_curl() { local o="" a prev=""; for a in "$@"; do [[ "$prev" == -o ]] && o="$a"; prev="$a"; done; printf '%s<end>\n' "${*: -1}" > "$WORK/cg-url"; printf '%s' "$CG_STUB_BODY" > "$o"; printf '%s' "$CG_STUB_CODE"; }
         CG_STUB_CODE="$code" CG_STUB_BODY="$body" SENTRY_ACTIONS_RO_TOKEN=synthetic0sentry0token "${CG_READ:-_bhrg_cg_sent_id}" "$sid" ${CG_LIVE:+"$CG_LIVE"} ${CG_START:+"$CG_START"} 2>"$WORK/cg-err")"; rc=$?
  [[ -z "${CG_ERR:-}" ]] || grep -qF -- "$CG_ERR" "$WORK/cg-err" || ok=0
  for u in "$@"; do grep -qF -- "$u" "$WORK/cg-url" 2>/dev/null || ok=0; done
  if [[ "$out" == "$wout" && "$rc" -eq "$wrc" && "$ok" -eq 1 ]]; then pass "$label"; else fail "$label (want '$wout' rc=$wrc; got '$out' rc=$rc, url and stderr ok=$ok)" "$(cat "$WORK/cg-url" "$WORK/cg-err" 2>/dev/null)"; fi
}
# Sentry answers only the columns field= asks for, and the stub answers all of them, so F8-R1 pins each: without stage,
# host_name, host_id or detail the reader finds no id and a bastion replace PASSES; without timestamp it refuses.
# per_page is the full-page check's 100 (F8-R11).
cgread "F8-R1 the newest event of the current server names the id and its time; the query is the identity project, 72 h, dataset=errors, stage, host_name, host_id" "$CID_B $(date -ud 2026-12-09T10:20:00Z +%s)" 0 200 \
  "$(SENTRY_DOC "$PIN" "connector_id=$CID_B" "$PIN" "connector_id=$CID_X")" "$PIN" \
  "https://de.sentry.io/api/0/organizations/jikigai-eu/events/" "statsPeriod=72h" "dataset=errors" "project%3Abastion-identity%20" "stage%3Atunnel_connector" "host_name%3Asoleur-bastion" "host_id%3A$PIN" \
  "&per_page=100&sort=-timestamp&field=timestamp&field=stage&field=host_name&field=host_id&field=detail<end>"
cgread "F8-R2 an event from another server id is never the current server's" "$CID_X $(date -ud 2026-12-09T10:19:00Z +%s)" 0 200 \
  "$(SENTRY_DOC "$OTHER" "connector_id=$CID_B" "$PIN" "connector_id=$CID_X")" "$PIN"
cgread "F8-R3 no event within 72 h -> none (an unknown id)" "none" 0 200 '{"data":[]}' "$PIN"
cgread "F8-R4 an event without a well-formed connector_id is skipped" "none" 0 200 "$(SENTRY_DOC "$PIN" "connector_id=")" "$PIN"
cgread "F8-R5 HTTP 500 -> unread, rc 1 (never none)" "unread" 1 500 '{"detail":"x"}' "$PIN"
cgread "F8-R6 a 200 without a data array -> unread, rc 1" "unread" 1 200 '{"detail":"x"}' "$PIN"
cgread "F8-R11 a full page (100 events) -> unread, rc 1: newer junk may hide the real event [ruling A]" "unread" 1 200 \
  "$(printf '{"data":[%s]}' "$(for _i in $(seq 100); do printf '%s{"stage":"x"}' "$([[ $_i -gt 1 ]] && echo ,)"; done)")" "$PIN"
say "F8-R11 the cause line names the restart loop, and web-2's connector before the power-off" "$(cat "$WORK/cg-err")" "cause=page_full" "restarting in a loop" "First confirm that web-2's connector is live" "$RB_POFF" "$POFF" "owner's typed go" "a bastion replace"
cgread "F8-R12a a row whose detail is an empty string is complete: none" "none" 0 200 "$(SENTRY_DOC "$PIN" "")" "$PIN"
# A complete row, then one without a column: the answer is not evidence of "no id", nor of which id is the latest (limit 4).
r_f8r13() { # <column> [missing]
  CG_ERR="cause=columns_missing" cgread "F8-R13 the second row's $1 is ${2:-null} -> unread, never the first row's id" "unread" 1 200 \
    "$(SENTRY_DOC "$PIN" "connector_id=$CID_B" "$PIN" "connector_id=$CID_X" | jq -c --arg c "$1" --arg how "${2:-null}" 'if $how == "null" then .data[1][$c] = null else del(.data[1][$c]) end')" "$PIN"
}
for _c in stage host_name host_id timestamp detail; do r_f8r13 "$_c"; done
r_f8r13 host_id missing
r_f8r12() { cgread "F8-R12 a 200 whose data is an object -> unread, rc 1, never none" "unread" 1 200 '{"data":{}}' "$PIN"; }
r_f8r12
# (#13918 V-4) The 90-day read: `seen` only on a row of this server that carries exactly the live id.
cgever() { CG_READ=_bhrg_cg_sent_ever CG_LIVE="$CID_B" cgread "$@"; }
r_f8r17() { cgever "F8-R17 a row with the live id from this server: seen; 90 days, this host_id, the live id in the query" seen 0 200 "$(SENTRY_DOC "$PIN" "connector_id=$CID_B")" "$PIN" \
  "https://de.sentry.io/api/0/organizations/jikigai-eu/events/" "statsPeriod=90d" "dataset=errors" "project%3Abastion-identity%20" "stage%3Atunnel_connector" "host_name%3Asoleur-bastion" "host_id%3A$PIN" "detail%3A%22%2A$CID_B%2A%22" \
  "&per_page=100&sort=-timestamp&field=timestamp&field=stage&field=host_name&field=host_id&field=detail<end>"; }
r_f8r17
r_f8r17n() { cgever "F8-R17 no row: none" none 0 200 '{"data":[]}' "$PIN"; }
r_f8r17n
r_f8r17h() { cgever "F8-R17 only the old server sent the live id: none" none 0 200 "$(SENTRY_DOC "$OTHER" "connector_id=$CID_B")" "$PIN"; }
r_f8r17h
r_f8r17x() { cgever "F8-R17 another id from this server: none" none 0 200 "$(SENTRY_DOC "$PIN" "connector_id=$CID_X")" "$PIN"; }
r_f8r17x
cgever "F8-R17 the live id inside a longer word is not that id: none" none 0 200 "$(SENTRY_DOC "$PIN" "connector_id=${CID_B}0")" "$PIN"
cgever "F8-R17 another stage or host name: none" none 0 200 "$(SENTRY_DOC "$PIN" "connector_id=$CID_B" "$PIN" "connector_id=$CID_B" | jq -c '.data[0].stage = "x" | .data[1].host_name = "x"')" "$PIN"
CG_ERR="cause=http_500" cgever "F8-R17 HTTP 500: unread, rc 1" unread 1 500 "$(SENTRY_DOC "$PIN" "connector_id=$CID_B")" "$PIN"
r_f8r17c() { CG_ERR="cause=columns_missing" cgever "F8-R17 a row without its host_id beside a good one: unread, rc 1" unread 1 200 "$(SENTRY_DOC "$PIN" "connector_id=$CID_B" "$PIN" "connector_id=$CID_B" | jq -c '.data[1].host_id = null')" "$PIN"; }
r_f8r17c
r_f8r17f() { CG_ERR="cause=page_full" cgever "F8-R17 a full page without the id may hide it: unread, rc 1" unread 1 200 "$(SENTRY_DOC "$PIN" "connector_id=$CID_X" | jq -c '.data = [range(100) as $i | .data[0]]')" "$PIN"; }
r_f8r17f
CG_ERR="cause=live_id_malformed" CG_READ=_bhrg_cg_sent_ever CG_LIVE="${CID_B:0:8}" cgread "F8-R17 a partial id is never asked for: unread, rc 1" unread 1 200 '{"data":[]}' "$PIN"
# (F12) The contradiction read: any OTHER id of this server sent more than the margin after the live connector's start.
cgother() { CG_READ=_bhrg_cg_sent_other CG_LIVE="$CID_B" CG_START="${CG_START:-$T_RUN}" cgread "$@"; }
T_1020=$((T_RUN + 1200)); T_1019=$((T_RUN + 1140))  # SENTRY_DOC's first two rows
r_f8r19() { cgother "F8-R19 another id after the start: its id and time; 90 days, the live id left out, from the start plus the margin" "$CID_X $T_1020" 0 200 "$(SENTRY_DOC "$PIN" "connector_id=$CID_X")" "$PIN" \
  "statsPeriod=90d" "project%3Abastion-identity%20" "host_id%3A$PIN" "%20%21detail%3A%22%2A$CID_B%2A%22%20timestamp%3A%3E2026-12-09T10%3A02%3A00&"; }
r_f8r19u() { cgother "F8-R19 the live id is the newest row and two others lie below it: the newer of them is found" "$CID_X $T_1019" 0 200 "$(SENTRY_DOC "$PIN" "connector_id=$CID_B" "$PIN" "connector_id=$CID_X" "$PIN" "connector_id=$CID_W")" "$PIN"; }
r_f8r19m() { CG_START=$((T_1020 - 120)) cgother "F8-R19 another id exactly 120 s after the start (a send in flight across a restart): none" none 0 200 "$(SENTRY_DOC "$PIN" "connector_id=$CID_X")" "$PIN"; }
r_f8r19n() { CG_START=$((T_1020 - 121)) cgother "F8-R19 another id 121 s after the start: found" "$CID_X $T_1020" 0 200 "$(SENTRY_DOC "$PIN" "connector_id=$CID_X")" "$PIN"; }
r_f8r19h() { cgother "F8-R19 another server's id: none" none 0 200 "$(SENTRY_DOC "$OTHER" "connector_id=$CID_X")" "$PIN"; }
r_f8r19g() { cgother "F8-R19 another stage or host name: none" none 0 200 "$(SENTRY_DOC "$PIN" "connector_id=$CID_X" "$PIN" "connector_id=$CID_X" | jq -c '.data[0].stage = "other" | .data[1].host_name = "other"')" "$PIN"; }
r_f8r19f() { CG_ERR="90-day contradiction read failed cause=page_full" cgother "F8-R19 a full page without another id may hide one: unread, rc 1" unread 1 200 "$(SENTRY_DOC "$PIN" "connector_id=$CID_B" | jq -c '.data = [range(100) as $i | .data[0]]')" "$PIN"; }
r_f8r19t() { CG_ERR="cause=event_projection_failed" cgother "F8-R19 another id whose time does not parse: unread, rc 1" unread 1 200 "$(SENTRY_DOC "$PIN" "connector_id=$CID_X" | jq -c '.data[0].timestamp = "x"')" "$PIN"; }
r_f8r19e() { CG_ERR="cause=http_500" cgother "F8-R19 HTTP 500: unread, rc 1" unread 1 500 '{"data":[]}' "$PIN"; }
r_f8r19; r_f8r19u; r_f8r19m; r_f8r19n; r_f8r19h; r_f8r19g; r_f8r19f; r_f8r19t; r_f8r19e
r_f8r19s() { cgother "F8-R19 a time with a fraction of a second reads" "$CID_X $T_1020" 0 200 "$(SENTRY_DOC "$PIN" "connector_id=$CID_X" | jq -c '.data[0].timestamp = "2026-12-09T10:20:00.123456+00:00"')" "$PIN"; }
r_f8r19w() { cgother "F8-R19 another id inside a longer word is no id: none" none 0 200 "$(SENTRY_DOC "$PIN" "connector_id=${CID_X}0")" "$PIN"; }
r_f8r19o() { cgother "F8-R19 rows out of order: the newest other id is found" "$CID_W $T_1020" 0 200 "$(SENTRY_DOC "$PIN" "connector_id=$CID_W" "$PIN" "connector_id=$CID_X" | jq -c '.data |= reverse')" "$PIN"; }
cg_page() { SENTRY_DOC "$PIN" "connector_id=$CID_X" "$PIN" "connector_id=$CID_B" | jq -c --argjson n "$1" --argjson x "$2" '.data = (.data as $d | [range($n) | $d[1]] + [range($x) | $d[0]])'; }
r_f8r19p() { cgother "F8-R19 99 rows without another id are not a full page: none" none 0 200 "$(cg_page 99 0)" "$PIN"; }
r_f8r19q() { cgother "F8-R19 a full page that holds another id: found" "$CID_X $T_1020" 0 200 "$(cg_page 99 1)" "$PIN"; }
r_f8r19s; r_f8r19w; r_f8r19o; r_f8r19p; r_f8r19q
CG_ERR="cause=start_malformed" CG_READ=_bhrg_cg_sent_other CG_LIVE="$CID_B" CG_START="2026-12-09" cgread "F8-R19 a start that is no epoch is never computed with: unread, rc 1" unread 1 200 '{"data":[]}' "$PIN"
CG_ERR="cause=live_id_malformed" CG_READ=_bhrg_cg_sent_other CG_LIVE="${CID_B:0:8}" CG_START="$T_RUN" cgread "F8-R19 a partial id is never asked for: unread, rc 1" unread 1 200 '{"data":[]}' "$PIN"

# (F12) Both forgeries and the genuine restarts, end to end: the real judge and the real Sentry readers; only the census, the
# server list and bc_curl are stand-ins. The bc_curl stand-in is a small Sentry: it applies the query it is sent (period,
# host_id, the detail terms, timestamp) to $CG_EV, `<host_id> <id> <epoch>` lines, newest 100 first.
cat > "$WORK/sentry-sim.py" <<'PY'
import datetime, json, os, re, sys, urllib.parse
url, now, ev, out = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
if not os.path.isabs(out): sys.exit("output path not absolute: " + out)
q = urllib.parse.parse_qs(urllib.parse.urlsplit(url).query)
terms = q["query"][0]
m = re.fullmatch(r'project:bastion-identity stage:tunnel_connector host_name:soleur-bastion host_id:(\d+)((?: (?:!?detail:"\*[0-9a-f-]{36}\*"|timestamp:>[0-9T:-]{19}))*)', terms)
if not m: sys.exit("query not understood: " + terms)
per = q["statsPeriod"][0]; span = int(per[:-1]) * {"h": 3600, "d": 86400}[per[-1]]
rows = [(h, i, int(t)) for h, i, t in (l.split() for l in ev.splitlines() if l.strip())]
rows = [r for r in rows if r[0] == m[1] and now - span <= r[2] <= now]
for neg, want, after in re.findall(r'(!?)detail:"\*([0-9a-f-]{36})\*"|timestamp:>(\S+)', m[2]):
    if after:
        c = datetime.datetime.fromisoformat(after + "+00:00").timestamp(); rows = [r for r in rows if r[2] > c]
    else: rows = [r for r in rows if (r[1] == want) != bool(neg)]
rows.sort(key=lambda r: -r[2])
with open(out, "w", encoding="utf-8") as fh:
    fh.write(json.dumps({"data": [{"timestamp": datetime.datetime.fromtimestamp(t, datetime.timezone.utc).isoformat(), "stage": "tunnel_connector",
        "host_name": "soleur-bastion", "host_id": h, "detail": "connector_id=" + i} for h, i, t in rows[:int(q["per_page"][0])]]}))
PY
CG_NOW=$((T_RUN + 10 * 86400 + 7200))
# daily <server> <id> <from epoch> <n>: n daily sends
daily() { local i; for ((i = 0; i < $4; i++)); do echo "$1 $2 $(($3 + i * 86400))"; done; }
# cgsim <label> <want-rc> <substring> <target> <pin> <live id>: one live connector, started at T_RUN, judged on $CG_EV
cgsim() {
  local label="$1" wrc="$2" msg="$3" out rc
  cases=$((cases + 1))
  out="$( date() { echo "$CG_NOW"; }; CG_SIM_BODY="$(cg_census "$6")"
    _bhrg_cg_census() { printf '%s' "$CG_SIM_BODY" > "$1"; echo 200; }
    _bhrg_cg_expected() { echo 2; }
    _bhrg_cg_servers() { printf '{"servers":[{"id":%s,"name":"soleur-bastion","status":"%s","created":"%s"}]}' "$PIN" "${CG_STATUS:-running}" "${CG_BORN_AT:-2026-12-01T00:00:00Z}"; }
    bc_curl() { local o="" a prev=""; for a in "$@"; do [[ "$prev" == -o ]] && o="$a"; prev="$a"; done; python3 -I "$WORK/sentry-sim.py" "${*: -1}" "$CG_NOW" "$CG_EV" "$o" || { printf 400; return 0; }; printf 200; }
    export SENTRY_ACTIONS_RO_TOKEN=synthetic0sentry0token
    if [[ -n "${CG_PLAN:-}" ]]; then cg_plan_form "$CG_PLAN"; else bastion_connector_guard_live "$4" "$5"; fi 2>&1)"; rc=$?
  CG_SIM_OUT="$out"
  if [[ "$rc" -eq "$wrc" && "$out" == *"$msg"* ]]; then pass "$label"; else fail "$label (want rc=$wrc naming '$msg'; rc=$rc)" "$out"; fi
}
cg_plan_form() { # <bastion|web-2>: the plan form on a plan that deletes that one host; terraform is a stand-in
  local d='{"mode":"managed","type":"hcloud_server","name":"bastion","change":{"actions":["delete","create"],"before":{"id":"'"$PIN"'"}}}'
  [[ "$1" == bastion ]] || d='{"mode":"managed","type":"hcloud_server","name":"web","index":"web-2","change":{"actions":["delete","create"],"before":{"id":"7"}}}'
  terraform() { printf '{"resource_changes":[%s]}' "$d"; }
  : > "$WORK/f12.tfplan"; bastion_connector_guard_plan "$WORK/f12.tfplan"
}
r_f12a() { CG_EV="$(daily "$PIN" "$CID_B" $((T_RUN + 5)) 11; echo "$PIN $CID_X $((CG_NOW - 60))")" cgsim "F8-F1 FORGED: the bastion holds the only connector and a newer false id hides its own: a bastion replace refuses" 1 "IDENTITY CONTRADICTED" bastion "$PIN" "$CID_B"; }
r_f12b() { CG_EV="$(daily "$PIN" "$CID_B" $((T_RUN - 3600)) 11; echo "$PIN $CID_W $((CG_NOW - 60))")" cgsim "F8-F2 FORGED: web-2 holds the only connector and a false event names it as the bastion's: a web-2 replace refuses" 1 "IDENTITY CONTRADICTED" web-2 - "$CID_W"; }
r_f12c() { CG_EV="$(daily "$PIN" "$CID_B" $((T_RUN - 3600)) 6; echo "$PIN $CID_W $((CG_NOW - 4 * 86400))")" cgsim "F8-F3 FORGED, the 90-day path: no id in 72 h and an older false event: a web-2 replace refuses" 1 "IDENTITY CONTRADICTED" web-2 - "$CID_W"; }
r_f12d() { CG_EV="$(daily "$PIN" "$CID_X" $((T_RUN - 5 * 86400)) 5; daily "$PIN" "$CID_B" $((T_RUN + 3600)) 10)" cgsim "F8-F4 genuine: the bastion restarted after web-2's connector had started, and is cut: a bastion replace passes" 0 "before its last send" bastion "$PIN" "$CID_W"; }
r_f12e() { CG_EV="$(daily "$PIN" "$CID_X" $((T_RUN - 5 * 86400)) 5; echo "$PIN $CID_X $((T_RUN + 77))"; daily "$PIN" "$CID_B" $((T_RUN + 5)) 11)" cgsim "F8-F5 genuine: the bastion restarted (one old send still in flight) and holds the only connector: a web-2 replace passes" 0 "holds no live connector" web-2 - "$CID_B"; }
r_f12f() { CG_NOW=$((T_RUN + 85 * 86400 + 7200)) CG_EV="$(daily "$PIN" "$CID_X" $((T_RUN - 5 * 86400)) 5; daily "$PIN" "$CID_B" $((T_RUN + 5)) 86; daily "$PIN" "$CID_B" $((T_RUN + 9)) 20)" cgsim "F8-F6 genuine: more than 100 sends of the live id in 90 days are no full page: a web-2 replace passes" 0 "holds no live connector" web-2 - "$CID_B"; }
r_f12g() { CG_PLAN=bastion CG_EV="$(daily "$PIN" "$CID_B" $((T_RUN + 5)) 11; echo "$PIN $CID_X $((CG_NOW - 60))")" cgsim "F8-F7 FORGED, the plan form: an apply that deletes the bastion refuses" 1 "IDENTITY CONTRADICTED" - - "$CID_B"; }
r_f12h() { CG_PLAN=web-2 CG_EV="$(daily "$PIN" "$CID_B" $((T_RUN - 3600)) 11; echo "$PIN $CID_W $((CG_NOW - 60))")" cgsim "F8-F8 FORGED, the plan form: an apply that deletes web-2 refuses" 1 "IDENTITY CONTRADICTED" - - "$CID_W"; }
r_f12i() { CG_BORN_AT="$RUN_LATE" CG_EV="$PIN $CID_W $((CG_NOW - 60))" cgsim "F8-F9 FORGED: a new bastion never sent an id, and one false event names web-2's older connector: a web-2 replace refuses" 1 "before the current bastion server was created" web-2 - "$CID_W"; }
r_f12j() { CG_EV="$(daily "$PIN" "$CID_B" $((T_RUN + 5)) 11)" cgsim "F8-F10 genuine: the bastion holds the only connector: a bastion replace refuses" 1 "$SOLE" bastion "$PIN" "$CID_B"; }
r_f12k() { CG_STATUS=off CG_EV="$(daily "$PIN" "$CID_B" $((T_RUN - 5 * 86400)) 5; echo "$PIN $CID_W $((CG_NOW - 60))")" cgsim "F8-F11 FORGED: the bastion is off, web-2's connector started after its last send, and one false event names that connector: a web-2 replace refuses" 1 "IDENTITY CONTRADICTED" web-2 - "$CID_W"; }
# A genuine bastion restart whose old id's send arrives last: its next daily send ends the contradiction, as the text says.
restart() { daily "$PIN" "$CID_X" $((T_RUN - 5 * 86400)) 5; echo "$PIN $CID_B $((T_RUN + 5))"; echo "$PIN $CID_X $((T_RUN + 77))"; }
r_f12l() { CG_NOW=$((T_RUN + 3600)) CG_EV="$(restart)" cgsim "F8-F12 genuine: the old id's send arrives after the new one's: a bastion replace refuses, and says what ends it" 1 "(within 25 h) ends this refusal, and the next dispatch then says SOLE LIVE CONNECTOR" bastion "$PIN" "$CID_B"; }
r_f12m() { CG_NOW=$((T_RUN + 26 * 3600)) CG_EV="$(restart; echo "$PIN $CID_B $((T_RUN + 25 * 3600))")" cgsim "F8-F13 the same after the next daily send: the bastion's sole connector, refuses under that name" 1 "$SOLE" bastion "$PIN" "$CID_B"; }
# The refusal must name no replace: the live connector may be web-2's, and a web-2 replace could then pass (the residual).
f12_say() { say "$1" "$(awk '/ABORT/' <<<"$CG_SIM_OUT")" "$2" "Replace neither host, and do not restart the live connector to clear this. Rehearse again (plan_only=true) after 10 minutes. If it repeats, re-dispatch once the census shows two live connectors: the guard then needs no event. Otherwise take it to the owner (bastion-host.md 'When IDENTITY CONTRADICTED repeats')" '!host-replace' '!Bring' '!BASTION ID UNREAD'; }
r_f12a; f12_say "F8-F1 the bastion refusal names no host to replace, and the way out that needs no event" "(${CID_X:0:8}, sent $((CG_NOW - 60)))"
r_f12b; f12_say "F8-F2 the web refusal says the same, with the other id's time" "(${CID_B:0:8}, sent $((T_RUN - 3600 + 10 * 86400)))"
say "F8-F2 that refusal does not promise that a daily send clears it" "$(awk '/ABORT/' <<<"$CG_SIM_OUT")" "IDENTITY CONTRADICTED" '!25 h'
r_f12k; f12_say "F8-F11 the refusal for a server that is off says the same" "Hetzner reports soleur-bastion (server $PIN) off. An off server runs no connector: that event is forged, or the census still lists the connector it ran before it went off."
say "F8-F14 the two headings that the guard names for sent ids stand in the runbook as printed" "$(grep -E '^[*][*](A pass that rests on sent ids|When IDENTITY CONTRADICTED repeats)[.][*][*]' "$ROOT/knowledge-base/engineering/operations/runbooks/bastion-host.md")" "**A pass that rests on sent ids.**" "**When IDENTITY CONTRADICTED repeats.**"
r_f12l; f12_say "F8-F12 the refusal after a genuine restart names no host to replace" "(${CID_X:0:8}, sent $((T_RUN + 77)))"
r_f12m
r_f12i; f12_say "F8-F9 the refusal for an older connector says the same" "started ($T_RUN)"
r_f12j; say "F8-F10 that refusal warns before it names the web-2 replace" "$(awk '/ABORT/' <<<"$CG_SIM_OUT")" "If web-2's connector may be running, replace neither host and take it to the owner. Otherwise bring web-2's connector up first (apply_target=web-host-replace"
r_f12c; r_f12d; r_f12e; r_f12f; r_f12g; r_f12h
cases=$((cases + 1))
if [[ "$CG_READS" == 1 ]] && o="$(SENTRY_ACTIONS_RO_TOKEN="" _bhrg_cg_sent_id "$PIN" 2>&1)"; then fail "F8-R7 an unbound SENTRY_ACTIONS_RO_TOKEN must fail the read" "$o"
elif [[ "$CG_READS" == 1 && "$o" == *"unread"* && "$o" == *"SENTRY_ACTIONS_RO_TOKEN"* ]]; then pass "F8-R7 an unbound SENTRY_ACTIONS_RO_TOKEN fails the read and names the cause"
else fail "F8-R7 an unbound SENTRY_ACTIONS_RO_TOKEN fails the read and names the cause" "${o:-}"; fi
cases=$((cases + 1)); rc=0
o="$(SENTRY_ACTIONS_RO_TOKEN="" "$BASH" "$GATE" sent-id "$PIN" 2>"$WORK/cg-err")" || rc=$?
if [[ "$rc" -eq 1 && "$o" == unread ]] && grep -q 'cause=SENTRY_ACTIONS_RO_TOKEN_unbound$' "$WORK/cg-err"; then pass "F8-R18 run as a command, sent-id prints the reader's answer and exits with its status"
else fail "F8-R18 run as a command, sent-id prints the reader's answer and exits with its status (rc=$rc out='$o')" "$(cat "$WORK/cg-err")"; fi
# The census read: the connections endpoint of the account + tunnel, the body to the file, the code on stdout.
cases=$((cases + 1))
if [[ "$CG_READS" == 1 ]]; then
  o="$(bc_curl() { local o="" a prev=""; for a in "$@"; do [[ "$prev" == -o ]] && o="$a"; prev="$a"; done; printf '%s\n' "${*: -1}" > "$WORK/cg-url"; printf '%s' "$C_W" > "$o"; printf 200; }
       CF_API_TOKEN=synthetic0cf0token TUNNEL_ACCOUNT_ID=0123456789abcdef0123456789abcdef TUNNEL_ID=7e570000-0000-4000-8000-000000000001 \
       _bhrg_cg_census "$WORK/cg-body" 2>&1)"
  if [[ "$o" == 200 ]] && cmp -s <(printf '%s' "$C_W") "$WORK/cg-body" \
     && grep -qxF "https://api.cloudflare.com/client/v4/accounts/0123456789abcdef0123456789abcdef/cfd_tunnel/7e570000-0000-4000-8000-000000000001/connections" "$WORK/cg-url"; then
    pass "F8-R8 the census read GETs the tunnel's connections and returns the code"
  else fail "F8-R8 the census read GETs the tunnel's connections and returns the code" "$o"; fi
else fail "F8-R8 the census read (the read helpers are absent)"; fi
cases=$((cases + 1))
if [[ "$CG_READS" == 1 ]]; then
  o="$(doppler() { return 3; }; bc_curl() { echo CALLED > "$WORK/cg-url"; printf 200; }; : > "$WORK/cg-url"
       CF_API_TOKEN="" TUNNEL_ACCOUNT_ID=0123456789abcdef0123456789abcdef TUNNEL_ID=7e570000-0000-4000-8000-000000000001 _bhrg_cg_census "$WORK/cg-body" 2>&1)"
  if [[ "$o" == *000* && "$o" == *"doppler_cf_api_token_rc=3"* ]] && ! grep -q CALLED "$WORK/cg-url"; then
    pass "F8-R9 an unreadable CF_API_TOKEN reads as http 000 with its cause, and no request is made"
  else fail "F8-R9 an unreadable CF_API_TOKEN reads as http 000 with its cause" "$o"; fi
else fail "F8-R9 the census read (the read helpers are absent)"; fi
cases=$((cases + 1))
if [[ "$CG_READS" == 1 ]]; then
  o1="$(_bbv_servers_doc() { printf '{"servers":[{"id":%s,"name":"soleur-bastion"}]}' "$PIN" > "$1"; }; _bhrg_cg_bastion_sid web-2 - 2>&1)"; r1=$?
  o2="$(_bbv_servers_doc() { printf '{"servers":[]}' > "$1"; }; _bhrg_cg_bastion_sid web-2 - 2>&1)"; r2=$?
  o3="$(_bbv_servers_doc() { echo "bastion-boot-verify: Hetzner server read FAILED (http=503)"; return 1; }; _bhrg_cg_bastion_sid web-2 - 2>&1)"; r3=$?
  o4="$(_bbv_servers_doc() { printf '{"servers":[{"id":1},{"id":2}]}' > "$1"; }; _bhrg_cg_bastion_sid web-2 - 2>&1)"; r4=$?
  o5="$(_bbv_servers_doc() { echo CALLED; }; _bhrg_cg_bastion_sid bastion "$PIN" 2>&1)"; r5=$?
  o6="$(_bbv_servers_doc() { printf '{"servers":[{"id":%s,"name":"soleur-bastion","status":"running","created":"2026-12-09T10:00:00+00:00"}]}' "$PIN" > "$1"; }; _bhrg_cg_bastion_sid web-2 - 2>&1)"
  if [[ "$o1/$r1" == "$PIN -/0" && "$o6" == "$PIN $T_RUN" && "$o2/$r2" == "none/0" && "$r3" -eq 1 && "$o3" == *unread* && "$o3" == *"http=503"* && "$r4" -eq 1 && "$o4" == *unread* && "$o5/$r5" == "$PIN/0" ]]; then
    pass "F8-R10 the bastion's server id: web route reads Hetzner (one id and its creation, '-' when unreadable / none / a failed read or two servers unread), bastion route is the pin"
  else fail "F8-R10 the bastion's server id" "o1=$o1/$r1 o2=$o2/$r2 o3=$o3/$r3 o4=$o4/$r4 o5=$o5/$r5"; fi
else fail "F8-R10 the bastion's server id (the read helpers are absent)"; fi
# cgsid <label> <want> <status-json>: what the web route reads from one server document
cgsid() {
  local label="$1" want="$2" o
  cases=$((cases + 1))
  o="$(_bbv_servers_doc() { printf '{"servers":[{"id":%s,"name":"soleur-bastion"%s,"created":"2026-12-09T10:00:00+00:00"}]}' "$PIN" "$CG_ST" > "$1"; }; CG_ST="$3"; _bhrg_cg_bastion_sid web-2 - 2>&1)"
  if [[ "$o" == "$want" ]]; then pass "$label"; else fail "$label (want '$want')" "$o"; fi
}
r_f8r20o() { cgsid "F8-R20 web route, a server that is off: its id and the word off" "$PIN off" ',"status":"off"'; }
r_f8r20s() { cgsid "F8-R20 web route, a stopping server is not off: its creation" "$PIN $T_RUN" ',"status":"stopping"'; }
r_f8r20n() { cgsid "F8-R20 web route, no status: unread, never 'not off'" "$PIN -" ''; }
r_f8r20e() { cgsid "F8-R20 web route, an empty status: unread" "$PIN -" ',"status":""'; }
r_f8r20o; r_f8r20s; r_f8r20n; r_f8r20e

# cgstate <label> <want-out> <want-cause|-> <servers-json|FAIL>: _bhrg_cg_server_state on the pin. `-` always has a cause.
cgstate() {
  local label="$1" want="$2" cause="$3" CG_SRV_DOC="$4" out rc wrc=0  # a name the library does not use: its locals would hide it from the stand-in
  cases=$((cases + 1)); [[ "$want" != - ]] || wrc=1
  out="$(_bbv_servers_doc() {
           if [[ "$CG_SRV_DOC" == FAIL ]]; then rm -f -- "$1"; echo "bastion-boot-verify: Hetzner server read FAILED (http=503)"; return 1; fi
           printf '{"servers":%s}' "$CG_SRV_DOC" > "$1"; }
         _bhrg_cg_server_state "$PIN" 2>"$WORK/cg-err")"; rc=$?
  if [[ "$out" == "$want" && "$rc" -eq "$wrc" ]] && { [[ "$cause" == - && ! -s "$WORK/cg-err" ]] || grep -qE "cause=$cause\$" "$WORK/cg-err"; }; then pass "$label"
  else fail "$label (want '$want' cause=$cause; got '$out' rc=$rc)" "$(cat "$WORK/cg-err")"; fi
}
srv() { printf '{"id":%s,"name":"soleur-bastion"%s%s}' "$1" "${2:+,\"status\":\"$2\"}" "${3:+,\"created\":\"$3\"}"; }
CR=2026-12-09T11:00:00+00:00
cgstate "F8-R16 a running server prints its creation time" "$T_AFTER" - "[$(srv "$PIN" running "$CR")]"
r_f8r16s() { cgstate "F8-R16 a stopping server is not off" "$T_AFTER" - "[$(srv "$PIN" stopping "$CR")]"; }
r_f8r16s
cgstate "F8-R16 an off server prints off" off - "[$(srv "$PIN" off "$CR")]"
r_f8r16p() { cgstate "F8-R16 the pinned server is absent beside another one that is off: unread" - server_unreadable "[$(srv "$OTHER" off "$CR")]"; }
r_f8r16p
cgstate "F8-R16 a failed server read: unread, naming it" - hetzner_read FAIL
cgstate "F8-R16 no status: unread" - server_unreadable "[$(srv "$PIN" "" "$CR")]"
cgstate "F8-R16 off without created: unread" - server_unreadable "[$(srv "$PIN" off)]"
cgstate "F8-R16 a malformed created: unread" - server_unreadable "[$(srv "$PIN" running yesterday)]"

# F8 mutations (Guard 4 rows 1, 2, 3, 5): one exact replacement in a scratch copy of the library; every named row must
# FAIL against the mutant while the must-PASS today's-shape row still passes (so the edit weakened one arm only).
r_f81() { cgrow "F8-1" PASS "inert" web-2 - 200 "$C_W" none; }
r_f84() { cgrow "F8-4" RED "CENSUS UNREADABLE" web-2 - 503 'upstream' none; }
r_f86() { cgrow "F8-6" PASS "0 live" web-2 - 200 "$C_0" "$CID_B"; }
r_f89() { cgrow "F8-9" RED "$SOLE" bastion "$PIN" 200 "$C_B" "$CID_B"; }
r_f823() { cgrow "F8-23" RED "IDENTITY UNKNOWN" web-2 - 200 "$C_W" none 2 -; }
r_f813() { cgrow "F8-13" RED "IDENTITY STALE" bastion "$PIN" 200 "$C_W" "$CID_B" 1 "$T_BEFORE"; }
r_f815() { cgrow "F8-15" PASS "not the only live" bastion "$PIN" 200 "$C_WB" unread; }
r_f830() { cgrow "F8-30" PASS "not the only live" web-2 - 200 "$C_WBX" unread; }
r_f826() { cgrow "F8-26" PASS "0 live" web-2 - 200 "$C_0" unread; }
# cg_mut <src> <dst> <from> <to>: exactly one replacement, proven to have landed; a shell script stays well formed. A
# wrong number of occurrences says on stderr which file and anchor, so a valid edit of that file shows what to change here.
cg_mut() {
  python3 -I - "$@" <<'PY' && ! cmp -s "$1" "$2" && { [[ "$(head -n 1 "$1")" != *bash* ]] || bash -n "$2" 2>/dev/null; }
import sys
s, d, a, b = sys.argv[1:]
t = open(s).read()
if t.count(a) != 1: sys.exit("mutation did not land: %d occurrences in %s of the anchor: %s" % (t.count(a), s, a.strip().splitlines()[0]))
open(d, "w").write(t.replace(a, b))
PY
}
# cg_tree <dir> <from> <to>: a scratch copy of the library with one mutation, beside every file it reads.
cg_tree() {
  local d="$1"
  assert_fixture_dir "$d"
  mkdir -p "$d/tests/scripts/lib" "$d/scripts/lib" "$d/apps/web-platform/infra"
  cp "$ROOT"/tests/scripts/lib/{plan-gate-preamble.sh,bastion-gate-common.sh,jump-holder-gate.sh,bastion-resources.txt} "$d/tests/scripts/lib/"
  cp "$ROOT"/scripts/lib/{jump-holder.sh,tunnel-config-read.sh,bearer-curl.sh,bastion-boot-verify.sh} "$d/scripts/lib/"
  cp "$ROOT/scripts/tunnel-connector-census.sh" "$d/scripts/"
  cp "$ROOT/apps/web-platform/infra/tunnel-connector-holders.lock" "$d/apps/web-platform/infra/"
  cg_mut "$GATE" "$d/tests/scripts/lib/bastion-host-replace-gate.sh" "$2" "$3"
}
CGM=0
cgmrow() { # <label> <from> <to> <row-fn>...
  local label="$1" from="$2" to="$3" d r b
  shift 3
  cases=$((cases + 1)); CGM=$((CGM + 1)); d="$WORK/cgm$CGM"
  if ! cg_tree "$d" "$from" "$to"; then fail "F8 mutation did not land: $label"; return; fi
  r="$(source "$d/tests/scripts/lib/bastion-host-replace-gate.sh" >/dev/null 2>&1; CG_FN=bastion_connector_guard; passes=0; fails=0
       for f in "$@"; do "$f" >/dev/null 2>&1; done; printf '%s %s' "$passes" "$fails")"
  b="$(source "$d/tests/scripts/lib/bastion-host-replace-gate.sh" >/dev/null 2>&1; CG_FN=bastion_connector_guard; passes=0; fails=0
       r_f81 >/dev/null 2>&1; printf '%s %s' "$passes" "$fails")"
  if [[ "$r" == "0 $#" && "$b" == "1 0" ]]; then pass "F8 mutation caught: $label"; else fail "F8 mutation SURVIVED: $label (rows passes/fails=$r of $#, must-PASS=$b)"; fi
}
cgmrow "G4-M1 census_unavailable treated as pass (the unreadable-census row F8-4)" \
  '  if [[ "$v" == census_unavailable || ! "$n" =~ ^(-1|[0-9]+)$ ]]; then' \
  '  if [[ "$v" == census_unavailable ]]; then echo "${g}: PASS — mutant"; return 0; fi; if false; then' r_f84
cgmrow "G4-M2 the inert pass ignores the holders count (C-b merged, one live, no bastion id: web-2 must refuse)" \
  '    if [[ "$expected" -eq 1 ]]; then' \
  '    if true; then' r_f823
cgmrow "G4-M6 the bastion id judged at n >= 2 (an unread id there must not refuse) [ruling 1]" \
  '  if [[ "$n" -ge 2 ]]; then' \
  '  if [[ "$n" -ge 2 && "$bid" != unread ]]; then' r_f815 r_f830
cgmrow "G4-M7 the unread abort above the zero-live pass (the census page's recovery must pass) [ruling 1]" \
  '  echo "${g}: target=${target} live=${n/#-1/unknown} ids=${short} bastion_id=${bid:0:8} expected=${expected} serving=${serving} pending=${pending} unmarked=${unmarked}"' \
  '  echo "${g}: target=${target} live=${n}"; if [[ "$bid" == unread ]]; then _bhrg_cg_abort "$g" "mutant"; return 1; fi' r_f826
cgmrow "G4-M8 the stale-id check dropped (a restart's lost send must refuse) [ruling C]" \
  '  if [[ "$bt" == - || "$ra" == unread ]] || (( ra + _BHRG_SEND_MARGIN >= bt )); then' \
  '  if false; then' r_f813
cgmrow "G4-M9 a start exactly 120 s before the send accepted (limit 5)" \
  '(( ra + _BHRG_SEND_MARGIN >= bt ))' '(( ra + _BHRG_SEND_MARGIN > bt ))' r_f855
cgmrow "G4-M25 the margin before the send dropped" '_BHRG_SEND_MARGIN=120' '_BHRG_SEND_MARGIN=0' r_f855
cgmrow "G4-M26 the margin one second longer" '_BHRG_SEND_MARGIN=120' '_BHRG_SEND_MARGIN=121' r_f856
cgmrow "G4-M27 an unread start taken as an early one when an id is known" ' || "$ra" == unread ]] || ((' ' ]] || ((' r_f857
cgmrow "G4-M10 any readable server state taken as off" \
  '"$st" == off ]] && ((' '"$st" != - ]] && ((' r_f838
cgmrow "G4-M11 a start in the second of the server's creation accepted" \
  '(( ra < st ))' '(( ra <= st ))' r_f838
cgmrow "G4-M12 entries counted, not distinct ids (limit 2)" \
  'else "ok \([$n, 1] | min)"' 'else "ok \($n)"' r_f8l18
cgmrow "G4-M13 the distinct ids counted even when they are more than the entries" \
  'if $k >= 2 and $n >= 2 then "ok \([$k, $n] | min)"' 'if $k >= 2 then "ok \($k)"' r_f854
cgmrow "G4-M14 the entries whose conns is no array kept in the count" \
  'select((.conns | type) == "array") | .conns |= map(' 'select(.conns != null) | .conns |= map(' r_f846a
cgmrow "G4-M15 only the first entry checked for a conns array (limit 3)" \
  'any(.result[]; (.conns | type) != "array")' 'any(.result[:1][]; (.conns | type) != "array")' r_f844 r_f845
cgmrow "G4-M16 the latest start taken over the readable entries only" \
  'if ($2 == "unread") bad = 1' 'if ($2 == "unread") next' r_f840b1 r_f840b2
cgmrow "G4-M17 the earliest start used" \
  'if ($2 + 0 > m + 0) m = $2' 'if (!m || $2 + 0 < m + 0) m = $2' r_f843
cgmrow "G4-M18 off ignored in the guard when an entry has no conns" \
  '(( n == 1 || n == -1 ))' '(( n == 1 ))' r_f849off
cgmrow "G4-M19 the server state not read when an entry has no conns" \
  '"$v" != census_unavailable && "$target" == bastion' '"$v" != census_unavailable && "$target" == mutant' r_f8l21
cgmrow "G4-M20 off accepted on an HTTP failure" \
  '  if [[ "$v" == census_unavailable || ! "$n" =~ ^(-1|[0-9]+)$ ]]; then' '  if [[ "$v" == census_unavailable && "$st" != off ]]; then' r_f850
cgmrow "G4-M28 off accepted for a web host" \
  '  if [[ "$target" == bastion && "$st" == off ]] && ((' '  if [[ "$st" == off ]] && ((' r_f860w
cgmrow "G4-M29 two live entries without two readable ids taken as one connector" \
  'elif $n >= 2 and any($s[]; any(ids[]; readable | not)) then' 'elif false then' r_f818 r_f860w
cgmrow "G4-M30 is_pending_reconnect ignored" \
  '(try .is_pending_reconnect catch null) != true' 'true' r_f861 r_f861w r_f862 r_f8l24
cgmrow "G4-M31 one cut conn takes the whole connector for cut" \
  '.conns |= map(select((try .is_pending_reconnect catch null) != true))' '.conns |= (if any(.[]; (try .is_pending_reconnect catch null) == true) then [] else . end)' r_f863
cgmrow "G4-M32 every connector cut read as zero connectors" \
  'elif $n == 0 and $listed > 0 then' 'elif false then' r_f862
cgmrow "G4-M33 the ids read from the cut connectors too" \
  '"$(jq -c ".result |= map(${_BHRG_SERVING})" < "$1" 2>/dev/null)"' '"$(cat "$1")"' r_f861 r_f861w
cgmrow "G4-M36 a cut conn's id counted when its entry serves" \
  '.conns |= map(select((try .is_pending_reconnect catch null) != true)) | select(.conns | length > 0)' 'select(any(.conns[]; (try .is_pending_reconnect catch null) != true))' r_f865
cgmrow "G4-M37 the starts read from the live entries only" \
  "jq -r '.result[] | select((.conns | type) == \"array\" and (.conns | length) > 0)" "jq -r '.result[] | '\"\$_BHRG_SERVING\"'" r_f866
cgmrow "G4-M38 an entry that may list the live connector ignored" '$1 == "?" { bad = 1 } ' '' r_f868
cgmrow "G4-M39 a bastion replace refused while any entry is cut" '(( ra + _BHRG_SEND_MARGIN >= bt ))' '(( pending > 0 || ra + _BHRG_SEND_MARGIN >= bt ))' r_f867
cgmrow "G4-M34 the raw body not classified first (an object result walks as an empty census)" \
  '  if [[ "$v" == census_unavailable ]]; then echo "$v $n"; return 0; fi' '  :' r_f864
cgmrow "G4-M21 any status but running taken as off" \
  'if .status == "off"' 'if .status != "running"' r_f8r16s r_f8r20s
cgmrow "G4-M22 the first listed server read, not the pinned one" \
  'select((.id | tostring) == $pin)' 'select(true)' r_f8r16p
r_f8r13d() { r_f8r13 detail; }
cgmrow "G4-M23 only the first Sentry row checked for its columns (limit 4)" \
  '[.data[] | (.stage,' '[.data[:1][] | (.stage,' r_f8r13d
cgmrow "G4-M24 the Sentry column check dropped" \
  '| all(. != null)' '| true' r_f8r13d
cgmrow "G4-M40 the 90-day read counts another server's rows (V-4)" \
  '.host_name == "soleur-bastion" and (.host_id | tostring) == $sid and .detail' '.host_name == "soleur-bastion" and .detail' r_f8r17h
cgmrow "G4-M41 zero rows accepted as seen (V-4)" 'if any(.data[];' 'if (.data | length) == 0 or any(.data[];' r_f8r17n
cgmrow "G4-M48 a full page without the id taken as never sent (V-4)" 'elif (.data | length) >= 100 then "full"' 'elif false then "full"' r_f8r17f
cgmrow "G4-M42 any id of this server accepted (V-4)" 'connector_id=" + $live + "' 'connector_id=" + "[0-9a-f-]{36}" + "' r_f8r17x
cgmrow "G4-M43 the 90-day question asked for a bastion target with no id in 72 h (V-4)" '"$bid" == none && "$target" != bastion &&' '"$bid" == none &&' r_f8l29
cgmrow "G4-M44 the 90-day question asked although another id was sent (V-4)" '"$bid" == none && "$target" != bastion &&' '"$target" != bastion &&' r_f8l30
cgmrow "G4-M45 a failed 90-day read taken as never sent (V-4)" '          *) bid=unread bt=- ;;' '          *) ;;' r_f8l28 r_f8l35
cgmrow "G4-M46 a sent id ignored (V-4)" '          seen) ' '          mutant) ' r_f8l26
cgmrow "G4-M51 a bastion target's other latest id taken at its word (F12 case 1)" ' || [[ "$target" == bastion && "$bid" =~ $_BHRG_UUID_RE && "$bid" != "$live" ]]; }' '; }' r_f8l34 r_f8l35 r_f12a r_f12g
cgmrow "G4-M52 the contradiction never asked about (F12 case 2)" '        elif [[ "$target" != bastion ]]; then' '        elif false; then' r_f8l36 r_f8l37 r_f8l43 r_f12b r_f12c r_f12h
cgmrow "G4-M53 a contradiction not refused" '        elif [[ "$other" != none ]]; then' '        elif false; then' r_f8l36 r_f12b r_f12c
cgmrow "G4-M54 a failed contradiction read taken as none" 'if [[ "$other" == unread ]]; then bid=unread bt=-' 'if [[ "$other" == unread ]]; then :' r_f8l37 r_f8l39 r_f8l41
cgmrow "G4-M55 the latest start asked about" 'sort -n | sed -n 1p' 'sort -rn | sed -n 1p' r_f8l38 r_f8l39
cgmrow "G4-M56 only the newest row looked at" 'def other: ' 'def other: .data |= .[:1] | ' r_f8r19u
cgmrow "G4-M57 the margin dropped in the contradiction read" 'cut=$((ra + _BHRG_SEND_MARGIN))' 'cut=$ra' r_f8r19m r_f12e
cgmrow "G4-M58 the live id's own sends taken as another id" 'select(.id != $live)' 'select(true)' r_f8r19u
cgmrow "G4-M59 another server's id counted" '(.host_id | tostring) == $sid) | {id:' 'true) | {id:' r_f8r19h
cgmrow "G4-M60 a full page taken as no other id" 'elif $n >= 100 then "full"' 'elif false then "full"' r_f8r19f
cgmrow "G4-M61 an entry that may list the live connector passed over" ' $1 == "?" { print "unread" }' '' r_f8l40
cgmrow "G4-M65 a connector older than the bastion server taken for the bastion's" 'elif (( first < born )); then' 'elif false; then' r_f8l42 r_f8l45 r_f12i
cgmrow "G4-M68 an unread start or creation passed over" '[[ "$target" == bastion ]] || other=unread' ':' r_f8l39 r_f8l40 r_f8l41
cgmrow "G4-M66 a start after the census taken at its word" 'if (( first >= t0 )); then' 'if false; then' r_f8l43
cgmrow "G4-M67 another stage or host name counted" 'def other: [.data[] | select(.stage == "tunnel_connector" and .host_name == "soleur-bastion" and ' 'def other: [.data[] | select(' r_f8r19g
cgmrow "G4-M62 the live id's sends not left out of the query" '"!detail:\"*${live}*\" timestamp' '"timestamp' r_f8r19 r_f12f
cgmrow "G4-M64 a bastion target's contradiction told as its sole connector" 'seen) if [[ "$target" == bastion ]]; then' 'seen) if false; then' r_f8l34 r_f12a
cgmrow "G4-M63 the 72 h window used for the contradiction" '"&statsPeriod=90d" "!detail' '"&statsPeriod=72h" "!detail' r_f8r19 r_f12c
cgmrow "G4-M69 a bastion that is off taken for a running one" 'if [[ "$born" == off ]]; then' 'if false; then' r_f8l46 r_f8l47 r_f12k
cgmrow "G4-M70 an older connector's refusal not final on a bastion target" $'is not this bastion server\'s."\n          return 1' $'is not this bastion server\'s."\n          [[ "$target" == bastion ]] || return 1' r_f8l45
cgmrow "G4-M71 a start in the second of the census taken at its word" 'if (( first >= t0 )); then' 'if (( first > t0 )); then' r_f8l52
cgmrow "G4-M72 another id sent in the second of the census judged against it" '${other#* } >= t0 )); then' '${other#* } > t0 )); then' r_f8l49
cgmrow "G4-M73 only live entries' starts counted" '(.conns | length) > 0)
    | ([.conns[] | try .client_id catch null] | unique' '(.conns | length) > 0 and any(.conns[]; (try .is_pending_reconnect catch null) != true))
    | ([.conns[] | try .client_id catch null] | unique' r_f8l51
cgmrow "G4-M74 a server without a status taken for a running one" 'then error("no status") else . end' 'then . else . end' r_f8r20n r_f8r20e
cgmrow "G4-M49 a missing bastion server reported as unsent ids (V-4)" 'bid=none st=absent' 'bid=none' r_f8l32
cgmrow "G4-M50 absent accepted for a bastion target" '"$st" == absent && "$target" != bastion ]]' '"$st" == absent ]]' r_f8l32m
cgmrow "G4-M47 the power-off offered without a full live id (V-5)" '[[ "$k" -ge 1 ]] || wayout=""' ':' r_f849id
cgmrow "G4-M3 refuse at zero live (the zero-live row F8-6)" \
  '    echo "${g}: PASS — 0 live connectors: the tunnel is already dark, and this replace removes none."' \
  '    _bhrg_cg_abort "$g" "mutant: zero live"; return 1' r_f86
cgmrow "G4-M5 any expected_bastion_server_id exempt (the recovery-only exemption row F8-9)" \
  '  if [[ "$target" == bastion && "$pin" == none ]]; then' \
  '  if [[ "$target" == bastion && -n "$pin" ]]; then' r_f89
# H1 for F8: every RED row fails against a guard replaced by `return 0`.
cases=$((cases + 1))
# shellcheck disable=SC2329  # cg_neutered is called through CG_FN
r="$(cg_neutered() { echo "neutered: PASS"; return 0; }; CG_FN=cg_neutered; passes=0; fails=0
     for a in "${CG_RED_ARGS[@]}"; do eval "cgrow $a" >/dev/null 2>&1; done; printf '%s %s' "$passes" "$fails")"
if [[ "${#CG_RED_ARGS[@]}" -ge 47 && "$r" == "0 ${#CG_RED_ARGS[@]}" ]]; then pass "F8-H1: all ${#CG_RED_ARGS[@]} RED rows fail against a neutered guard"
else fail "F8-H1: RED rows=${#CG_RED_ARGS[@]} (floor 47), neutered passes/fails=$r"; fi

# ── F8-T (#13918 items 1 and 2): the host's sender against this guard's reader, both read from their live files ────
BC_CI="$ROOT/apps/web-platform/infra/bastion-cloud-init.yml"
BC_SH="$ROOT/apps/web-platform/infra/bastion-connector.sh"
# id_timer_check <cloud-init> <gate>: `ok ...` when the longest gap between two id sends with ONE scheduled send lost
# (two periods and the delay) is shorter than the lookback the guard queries, else 1 and the reason. The template is not YAML until rendered, so the entries (literal
# blocks) are cut out as text. Accepted: a host down, or two or more sends in a row lost: the
# guard then reads no id, and passes only on proof (F8-37, F8-L17). The service's [Service] keys are a closed set: a User= there could not read the 0600 DSN file.
id_timer_check() {
  python3 -I - "$1" "$2" <<'PY'
import re, sys
ci, gate = (open(p).read() for p in sys.argv[1:])
def no(why):
    print(why); sys.exit(1)
D = "/etc/systemd/system/bastion-connector-id."
entries = re.findall(r"^  - path: (\S+)\n    content: \|\n((?:      .*\n|[ \t]*\n)+)", ci, re.M)
every = re.findall(r"""^\s*(?:- )?["']?path["']?:\s*["']?([^\s"']+)""", ci, re.M)
paths = [p for p in every if p.startswith(D)]
drop = [p for p in every if re.search(r"/(?:bastion-(?:connector-)?\.)?(?:timer|service)\.d/", p)]
if drop: no("a drop-in overrides the id units: " + " ".join(drop))
if sorted(paths) != [D + "service", D + "timer"]:
    no("id unit entries are not exactly one service and one timer: " + " ".join(p[len(D):] for p in paths))
def section(path, name):
    body = [b for p, b in entries if p == path]
    if len(body) != 1: no("no `- path: <bare path>` entry followed by `content: |` for " + path)
    out, cur = [], None
    for line in (l.strip() for l in body[0].splitlines()):
        if re.fullmatch(r"\[\w+\]", line): cur = line[1:-1]
        elif line and line[0] not in "#;" and cur == name: out.append(line.split("=", 1) if "=" in line else [line, ""])
    return out
timer = section(D + "timer", "Timer")
if sorted(k for k, _ in timer) != ["OnCalendar", "RandomizedDelaySec"]:
    no("unexpected [Timer] keys: " + " ".join(k for k, _ in timer))
if section(D + "timer", "Install") != [["WantedBy", "timers.target"]]: no("the timer is not wanted by timers.target: it would not start again after a reboot")
timer = dict(timer)
PERIOD = {"daily": 86400}
if timer["OnCalendar"] not in PERIOD: no("unknown period OnCalendar=%s: add its seconds to PERIOD" % timer["OnCalendar"])
m = re.fullmatch(r"([0-9]+)(s|min|m|h|d)", timer["RandomizedDelaySec"])
if not m: no("unreadable RandomizedDelaySec=" + timer["RandomizedDelaySec"])
period, delay = PERIOD[timer["OnCalendar"]], int(m[1]) * {"s": 1, "min": 60, "m": 60, "h": 3600, "d": 86400}[m[2]]
# The 72 h reader's own body: the 90-day read of one exact id (_bhrg_cg_sent_ever, #13918 V-4) has its own period.
fn = re.findall(r"^_bhrg_cg_sent_id\(\) \{\n(.*?)^\}", gate, re.M | re.S)
if len(fn) != 1: no("%d _bhrg_cg_sent_id functions" % len(fn))
look = re.findall(r"statsPeriod=([^&\"\s]*)", fn[0])
if len(look) != 1 or not re.fullmatch(r"[1-9][0-9]*h", look[0]): no("the guard's lookback is not exactly one statsPeriod=<n>h: %s" % look)
look = int(look[0][:-1]) * 3600
gap = 2 * period + delay
if gap >= look: no("gap %ds with one lost send is not shorter than the lookback %ds" % (gap, look))
svc = section(D + "service", "Service")
if sorted(svc) != [["ExecStart", "/usr/local/sbin/bastion-connector.sh id"], ["Type", "oneshot"]]: no("the service does not run exactly the id mode, as root: %s" % svc)
on = re.findall(r"^\s+(?:timeout [0-9]+ )?systemctl enable --now ([\w.@ -]+)", ci, re.M)
if sum("bastion-connector-id.timer" in l.split() for l in on) != 1: no("no runcmd line enables the timer")
# The two path lines and the enable line, whatever directory or form another entry uses. A state read that ends in `|| :` is
# fine; without it a unit that is not running would end the boot script (set -e).
named = [l.strip() for l in ci.splitlines() if "bastion-connector-id" in l and not l.lstrip().startswith("#")
         and not re.fullmatch(r"(?:timeout [0-9]+ )?systemctl (?:show|status|is-active|is-enabled) [\w.@=, -]+(?: 2>&1 \| tr '\\n' ' ' > \$D)? \|\| :", l.strip())]
if len(named) != 3: no("another line names the id units: %s" % named)
# The whole line: units only, no option and nothing appended. When the failure arm opens a `{ ... }` block,
# require it to stay warning-only (no exit) and end with the warning emit before `}`.
en_lines = [l for l in named if re.fullmatch(r'timeout [1-9][0-9]+ systemctl enable --now (?:[\w@][\w.@-]*\.(?:service|timer) )+> \$D 2>&1 \|\| (?:_emit "[^"$`]*" \w+ warning|\{)', l)]
if not en_lines:
    no("the enable line has another shape: %s" % named)
if en_lines[0].endswith("|| {"):
    ci_lines = [l.strip() for l in ci.splitlines() if l.strip() and not l.lstrip().startswith("#")]
    idx = ci_lines.index(en_lines[0])
    arm = []
    closed = False
    for nxt in ci_lines[idx + 1:]:
        if nxt == "}":
            closed = True
            break
        arm.append(nxt)
    if not closed or not arm or not re.fullmatch(r'_emit "[^"$`]*" \w+ warning', arm[-1]) or any(re.search(r"\bexit\b", a) for a in arm):
        no("the enable line's failure arm is not a closed warning-only block: %s" % arm)
for u, want in (("service", ["Service"]), ("timer", ["Install", "Timer"])):
    got = sorted(re.findall(r"^\s*\[(\w+)\]", "".join(b for p, b in entries if p == D + u), re.M))
    if got != want: no("bastion-connector-id.%s has sections %s, want %s" % (u, got, want))
print("ok period=%d delay=%d gap=%d lookback=%d" % (period, delay, gap, look))
PY
}
IDT=0
IDT_SCHED=$'OnCalendar=daily\n      RandomizedDelaySec=1h'
# idtrow <label> <ok|reason> [ci|gate <from> <to>]: the check on the live files, or with one of them mutated.
idtrow() {
  local label="$1" want="$2" which="${3:-}" ci="$BC_CI" g="$GATE" out rc=0 d
  cases=$((cases + 1)); IDT=$((IDT + 1)); d="$WORK/idt$IDT"
  case "$which" in
    ci) cg_mut "$BC_CI" "$d" "$4" "$5" || { fail "$label (the mutation did not land)"; return; }; ci="$d" ;;
    gate) cg_mut "$GATE" "$d" "$4" "$5" || { fail "$label (the mutation did not land)"; return; }; g="$d" ;;
  esac
  out="$(id_timer_check "$ci" "$g" 2>&1)" || rc=$?
  if [[ "$want" == ok && "$rc" -eq 0 && "$out" == "ok "* ]] || [[ "$want" != ok && "$rc" -eq 1 && "$out" == *"$want"* ]]; then pass "$label ($out)"
  else fail "$label (want $want, rc=$rc)" "$out"; fi
}
idtrow "F8-T1 one lost daily send still leaves an id within the guard's lookback" ok
idtrow "F8-T1-M1 OnCalendar weekly is caught" "unknown period" ci "$IDT_SCHED" "${IDT_SCHED/=daily/=weekly}"
idtrow "F8-T1-M2 RandomizedDelaySec 24h, a gap equal to the lookback, is caught" "is not shorter than the lookback 259200s" ci "$IDT_SCHED" "${IDT_SCHED/=1h/=24h}"
idtrow "F8-T1-M3 an added AccuracySec is caught" "unexpected [Timer] keys" ci "$IDT_SCHED" "$IDT_SCHED"$'\n      AccuracySec=2d'
idtrow "F8-T1-M4 the timer dropped from the enable line is caught" "no runcmd line enables the timer" ci \
  "soleur-cloudflared.service bastion-connector-id.timer" "soleur-cloudflared.service"
idtrow "F8-T1-M5 a service that runs probe is caught" "does not run exactly the id mode" ci \
  "ExecStart=/usr/local/sbin/bastion-connector.sh id" "ExecStart=/usr/local/sbin/bastion-connector.sh probe"
IDT_ENTRY="  - path: /etc/systemd/system/bastion-connector-id.timer"
idtrow "F8-T1-M6 a second timer entry is caught" "not exactly one service and one timer" ci "$IDT_ENTRY" \
  "$IDT_ENTRY"$'\n    content: |\n      [Timer]\n      OnCalendar=weekly\n'"$IDT_ENTRY"
idtrow "F8-T1-M7 a gate without statsPeriod is caught, not read as zero" "not exactly one statsPeriod" gate "&statsPeriod=72h" ""
idtrow "F8-T1-M21 a 48 h lookback, which one lost send outlasts, is caught" "is not shorter than the lookback 172800s" gate "&statsPeriod=72h" "&statsPeriod=48h"
idtrow "F8-T1-M9 a timer without its [Install] section is caught" "not wanted by timers.target" ci \
  "$IDT_SCHED"$'\n      [Install]\n      WantedBy=timers.target' "$IDT_SCHED"
idtrow "F8-T1-M10 User= on the id service is caught" "does not run exactly the id mode" ci \
  "ExecStart=/usr/local/sbin/bastion-connector.sh id" $'ExecStart=/usr/local/sbin/bastion-connector.sh id\n      User=cloudflared'
idtrow "F8-T1-M11 a second schedule after a blank line is caught" "unexpected [Timer] keys" ci "$IDT_SCHED" "$IDT_SCHED"$'\n\n      OnCalendar=weekly'
idtrow "F8-T1-M12 a second timer entry under a quoted path is caught" "not exactly one service and one timer" ci "$IDT_ENTRY" \
  $'  - path: "/etc/systemd/system/bastion-connector-id.timer"\n    content: |\n      [Timer]\n      OnCalendar=weekly\n'"$IDT_ENTRY"
idtrow "F8-T1-M13 a drop-in for the timer's prefix is caught" "a drop-in overrides the id units" ci "$IDT_ENTRY" \
  $'  - path: /etc/systemd/system/bastion-.timer.d/10-x.conf\n    content: |\n      [Timer]\n      OnCalendar=weekly\n'"$IDT_ENTRY"
idtrow "F8-T1-M14 a later line that disables the timer is caught" "another line names the id units" ci \
  "      timeout 90 systemctl enable --now soleur-cloudflared.service bastion-connector-id.timer" \
  $'      systemctl disable bastion-connector-id.timer\n      timeout 90 systemctl enable --now soleur-cloudflared.service bastion-connector-id.timer'
idtrow "F8-T1-M15 a copy of the timer in a directory systemd reads first is caught" "another line names the id units" ci "$IDT_ENTRY" \
  $'  - path: /etc/systemd/system.control/bastion-connector-id.timer\n    content: |\n      [Timer]\n      OnCalendar=weekly\n'"$IDT_ENTRY"
idtrow "F8-T1-M16 must-PASS: a line that only reads the timer's state" ok ci \
  "      timeout 90 systemctl enable --now soleur-cloudflared.service bastion-connector-id.timer" \
  $'      timeout 10 systemctl show -p Result bastion-connector-id.timer 2>&1 | tr \'\\n\' \' \' > $D || :\n      timeout 90 systemctl enable --now soleur-cloudflared.service bastion-connector-id.timer'
idtrow "F8-T1-M17 a disable appended to the enable line is caught" "the enable line has another shape" ci \
  'bastion-connector-id.timer > $D 2>&1 || {' 'bastion-connector-id.timer > $D 2>&1 || { systemctl disable --now bastion-connector-id.timer;'
idtrow "F8-T1-M18 a [Unit] condition on the id service is caught" "bastion-connector-id.service has sections" ci \
  $'      Type=oneshot\n      ExecStart=/usr/local/sbin/bastion-connector.sh id' $'      Type=oneshot\n      ExecStart=/usr/local/sbin/bastion-connector.sh id\n      [Unit]\n      ConditionPathExists=/nope'
idtrow "F8-T1-M19 --runtime on the enable line (lost at the next reboot) is caught" "the enable line has another shape" ci \
  "bastion-connector-id.timer > \$D 2>&1" "bastion-connector-id.timer --runtime > \$D 2>&1"
idtrow "F8-T1-M20 a state read that can end the boot script is caught" "another line names the id units" ci \
  "      timeout 90 systemctl enable --now soleur-cloudflared.service bastion-connector-id.timer" \
  $'      systemctl is-active bastion-connector-id.timer\n      timeout 90 systemctl enable --now soleur-cloudflared.service bastion-connector-id.timer'
idtrow "F8-T1-M21 a fatal exit inside the connector enable failure arm is caught" "not a closed warning-only block" ci \
  '_emit "soleur-cloud-init boot stage" tunnel_connector_start warning' \
  $'exit 1\n        _emit "soleur-cloud-init boot stage" tunnel_connector_start warning'
idtrow "F8-T1-M8 must-PASS: RandomizedDelaySec 2h" ok ci "$IDT_SCHED" "${IDT_SCHED/=1h/=2h}"

# F8-T2: the real `id` mode's event, through the real reader. The fakes sit first on the script's PATH (its BCN_TEST
# seam); the fake curl answers the loopback diag read, records the identity project's POST body (code 200) and refuses anything else.
ST="$WORK/st"; mkdir -p "$ST/bin" "$ST/bin-norecord"
printf '%s\n' 'SENTRY_DSN=https://synthweb@web.sentry.invalid/1' 'SENTRY_ID_DSN=https://synthid@id.sentry.invalid/2' > "$ST/env"
printf '%s\n' "$PIN" > "$ST/iid"
cat > "$ST/bin/curl" <<SH
#!/usr/bin/env bash
url="" d="" prev=""
for a in "\$@"; do case "\$a" in *://*) url="\$a" ;; esac; [[ "\$prev" != -d ]] || d="\$a"; prev="\$a"; done
case "\$url" in
  http://127.0.0.1:20241/diag/tunnel) printf '{"connectorID":"%s"}' "$CID_B" ;;
  https://id.sentry.invalid/api/2/store/) printf '%s' "\$d" > "$ST/sent"; printf 200 ;;
  *) exit 64 ;;
esac
SH
# The host's name is the one bastion.tf gives the server, so a rename there that the reader's filter does not follow is red.
ST_HOST="$(sed -nE 's/^ *bastion_host_name *= *"([a-z0-9-]+)"$/\1/p' "$ROOT/apps/web-platform/infra/bastion.tf")"
[[ -n "$ST_HOST" && "$ST_HOST" != *$'\n'* ]] || harness "bastion.tf does not hold exactly one bastion_host_name literal"
printf '#!/usr/bin/env bash\necho %s\n' "$ST_HOST" > "$ST/bin/hostname"
chmod +x "$ST/bin/curl" "$ST/bin/hostname"
cp "$ST/bin/hostname" "$ST/bin-norecord/hostname"
# st_send <script> <fakes-dir> [extra-event]: the events body Sentry would answer for what the script sent (an extra
# event goes first), and the sent stage in $ST/stage. 1 when there is no such event, with the reason in $ST/why.
st_send() {
  local o rc=0
  : > "$ST/sent"; : > "$ST/stage"; echo "nothing was sent" > "$ST/why"
  BCN_TEST=1 BCN_BIN="$2" BCN_ENV="$ST/env" BCN_IID="$ST/iid" BCN_NFT=/dev/null BCN_CA=/dev/null bash "$1" id > "$ST/out" 2>&1 || rc=$?
  o="$(head -c 300 "$ST/out")"
  if [[ "$rc" -ne 0 ]]; then echo "$1 id exited $rc: $o" > "$ST/why"; return 1; fi
  [[ -s "$ST/sent" ]] || return 1
  if ! jq -er '.tags.stage | strings | select(. != "")' < "$ST/sent" > "$ST/stage" 2>/dev/null; then
    echo "$1 sent an event with no tags.stage: $(head -c 300 "$ST/sent")" > "$ST/why"; return 1
  fi
  jq -c --argjson extra "${3:-[]}" '{data: ($extra + [.tags | {timestamp: "2026-12-09T10:20:00+00:00", stage, host_name, host_id, detail}])}' < "$ST/sent"
}
ST_WANT="$CID_B $(date -ud 2026-12-09T10:20:00Z +%s)"
# strow <label> <script> [fakes-dir] [extra-event]
strow() {
  local body
  if ! body="$(st_send "$2" "${3:-$ST/bin}" "${4:-}")"; then cases=$((cases + 1)); fail "$1 ($(cat "$ST/why"))"; return; fi
  cgread "$1" "$ST_WANT" 0 200 "$body" "$PIN" "stage%3A$(cat "$ST/stage")%20"
}
strow "F8-T2 the stage the host sends is the stage the guard reads" "$BC_SH"
strow "F8-T2-M5 must-PASS: a newer event of another stage in the same body changes nothing" "$BC_SH" "$ST/bin" \
  "$(jq -nc --arg h "$PIN" --arg d "connector_id=$CID_X" '[{timestamp: "2026-12-09T10:30:00+00:00", stage: "tunnel_connector_id", host_name: "soleur-bastion", host_id: $h, detail: $d}]')"
# cg_flip <label> <row-fn> <signature-fn>: on a mutant, the row FAILS and the signature row (what the mutant answers
# instead) passes, so the red is for the named reason.
cg_flip() {
  local r s o="$WORK/flip"
  cases=$((cases + 1))
  r="$(passes=0; fails=0; "$2" > "$o.row" 2>&1; printf '%s %s' "$passes" "$fails")"
  s="$(passes=0; fails=0; "$3" > "$o.sig" 2>&1; printf '%s %s' "$passes" "$fails")"
  if [[ "$r" == "0 1" && "$s" == "1 0" ]]; then pass "$1"; else fail "$1 (row passes/fails=$r, signature=$s)" "row: $(cat "$o.row") signature: $(cat "$o.sig")"; fi
}
if cg_mut "$BC_SH" "$WORK/stmut.sh" "send SENTRY_ID_DSN tunnel_connector info" "send SENTRY_ID_DSN tunnel_conn info"; then
  st_row_mut() { strow "x" "$WORK/stmut.sh"; }
  st_sig_mut() { local b; b="$(st_send "$WORK/stmut.sh" "$ST/bin")" && grep -qx tunnel_conn "$ST/stage" && cgread "x" "none" 0 200 "$b" "$PIN"; }
  cg_flip "F8-T2-M1 a script that sends stage tunnel_conn is caught: the reader answers none" st_row_mut st_sig_mut
else cases=$((cases + 1)); fail "F8-T2-M1 (the mutation did not land)"; fi
if cg_mut "$ST/bin/curl" "$ST/bin-norecord/curl" "> \"$ST/sent\"" "> /dev/null" && chmod +x "$ST/bin-norecord/curl"; then
  st_row_norec() { strow "x" "$BC_SH" "$ST/bin-norecord"; }
  st_sig_norec() { if [[ "$(strow "x" "$BC_SH" "$ST/bin-norecord")" == *"(nothing was sent)"* ]]; then pass x; else fail x; fi; }
  cg_flip "F8-T2-M4 a fake curl that records no body is caught: nothing was sent" st_row_norec st_sig_norec
else cases=$((cases + 1)); fail "F8-T2-M4 (the mutation did not land)"; fi
if cg_tree "$WORK/cgclock" '      elif [[ "$bt" != - ]] && (( bt >= t0 ))' '      elif false'; then
  cg_clock_mut() { source "$WORK/cgclock/tests/scripts/lib/bastion-host-replace-gate.sh" >/dev/null 2>&1; r_f8l13; }
  cg_clock_sig() { source "$WORK/cgclock/tests/scripts/lib/bastion-host-replace-gate.sh" >/dev/null 2>&1
    cg_at "$CG_T0" "x" 0 "before its last send" "|ever $PIN $CID_W"; }
  cg_flip "F8-L13-M1 the sent-after-census refusal removed is caught by F8-L13: the mutant passes" cg_clock_mut cg_clock_sig
else cases=$((cases + 1)); fail "F8-L13-M1 (the mutation did not land)"; fi

# ── F8-N (#13918 item 8b): the two reads' retries, real curl through the real bc_curl against a loopback server ─────
# Each run is `bastion_connector_guard_live bastion <pin>` with only the network replaced: one live connector (web-2's)
# and the bastion's id sent after it started, so the guard passes only when BOTH reads succeed. The PATH shim maps the two
# API hosts to loopback and exits 64 on any other URL; --connect-to sends whatever is left to loopback too, so no request
# can leave this host. The 503 answers carry the 200's body: a guard that ignores the status cannot refuse by luck.
# The runs are started together (the persistent-503 ones wait 3 s in curl's backoff) and judged after they end.
NET="$WORK/net"; mkdir -p "$NET/bin"
printf '%s' "$C_W" > "$NET/census.json"
SENTRY_DOC "$PIN" "connector_id=$CID_B" > "$NET/sentry.json"
cat > "$NET/server.py" <<'PY'
import http.server, os, re, sys, threading
d = sys.argv[1]
BODY = {k: open("%s/%s.json" % (d, k), "rb").read() for k in ("census", "sentry")}
KEY = r"/([a-z0-9-]+)\.(ok|flap|down|cut)\.(ok|flap|down|cut)"
ROUTE = {"census": re.compile(KEY + r"/census/client/v4/accounts/[0-9a-f]{32}/cfd_tunnel/[0-9a-f-]{36}/connections"),
         "sentry": re.compile(KEY + r"/sentry/api/0/organizations/jikigai-eu/events/\?query=\S+")}
seen, lock = {}, threading.Lock()
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        for i, (kind, rx) in enumerate(ROUTE.items()):
            m = rx.fullmatch(self.path)
            if m: break
        else:
            self.send_error(404); return
        run, mode = m[1], m[2 + i]
        with lock:
            n = seen[run, kind] = seen.get((run, kind), 0) + 1
            with open("%s/%s.requests" % (d, run), "a") as f: f.write(kind + "\n")
        body = BODY[kind]
        self.send_response(503 if mode == "down" or (mode == "flap" and n == 1) else 200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body[:len(body) // 2] if mode == "cut" else body)
    def log_message(self, *a): pass
class S(http.server.ThreadingHTTPServer):
    daemon_threads, request_queue_size = True, 64
srv = S(("127.0.0.1", 0), H)
t = threading.Timer(300, os._exit, (1,)); t.daemon = True; t.start()  # outlives a killed suite by at most 300 s
with open(d + "/port.tmp", "w") as f: f.write(str(srv.server_address[1]))
os.rename(d + "/port.tmp", d + "/port")
srv.serve_forever()
PY
cat > "$NET/bin/curl" <<'SH'
#!/usr/bin/env bash
# The URL is not the last argument (bc_curl appends --config -), so every argument is looked at.
a=() n=0
for x in "$@"; do
  case "$x" in
    https://api.cloudflare.com/*) x="http://127.0.0.1:$CG_NET_PORT/$CG_NET_KEY/census/${x#https://api.cloudflare.com/}"; n=$((n + 1)) ;;
    https://de.sentry.io/*) x="http://127.0.0.1:$CG_NET_PORT/$CG_NET_KEY/sentry/${x#https://de.sentry.io/}"; n=$((n + 1)) ;;
    *://*) exit 64 ;;
  esac
  a+=("$x")
done
[[ "$n" -eq 1 ]] || exit 64
exec "$CG_REAL_CURL" "${a[@]}" --connect-to "::127.0.0.1:$CG_NET_PORT"
SH
chmod +x "$NET/bin/curl"
python3 -I "$NET/server.py" "$NET" > "$NET/server.log" 2>&1 &
CG_SRV_PID=$!
for _ in $(seq 1 300); do [[ -s "$NET/port" ]] && break; kill -0 "$CG_SRV_PID" 2>/dev/null || break; sleep 0.1; done
CG_NET_PORT="$(cat "$NET/port" 2>/dev/null)"
[[ "$CG_NET_PORT" =~ ^[0-9]+$ ]] || harness "the F8-N loopback server did not start within 30 s: $(tail -n 1 "$NET/server.log" 2>/dev/null)"
export CG_NET_PORT CG_REAL_CURL="$REAL_CURL"
for u in https://example.invalid/ http://api.cloudflare.com/client/v4/ api.cloudflare.com/client/v4/; do
  rc=0; CG_NET_KEY=shim.ok.ok "$NET/bin/curl" -sS --max-time 5 "$u" >/dev/null 2>&1 || rc=$?
  [[ "$rc" -eq 64 ]] || harness "the F8-N curl shim let $u through (rc=$rc, expected 64)"
done
CG_NET_PIDS=()
# cgnet_run <run> <census-mode> <sentry-mode> [library]: start one guard run (ok 200 | flap 503 then 200 | down 503 | cut
# 200 with half the body); its output, rc and requests land in $NET/<run>.*
cgnet_run() {
  ( if [[ -n "${4:-}" ]]; then source "$4" >/dev/null 2>&1; fi
    rc=0
    PATH="$NET/bin:$PATH" CG_NET_KEY="$1.$2.$3" CF_API_TOKEN=synthetic0cf0token SENTRY_ACTIONS_RO_TOKEN=synthetic0sentry0token \
      TUNNEL_ACCOUNT_ID=0123456789abcdef0123456789abcdef TUNNEL_ID=7e570000-0000-4000-8000-000000000001 \
      bastion_connector_guard_live bastion "$PIN" > "$NET/$1.out" 2>&1 || rc=$?
    echo "$rc" > "$NET/$1.rc" ) &
  CG_NET_PIDS+=("$!")
}
# cgnet <label> <run> <want-rc> <want-requests> <substring>...
cgnet() {
  local label="$1" run="$2" wrc="$3" wreq="$4" out rc req m ok=1
  shift 4
  cases=$((cases + 1))
  out="$(cat "$NET/$run.out" 2>/dev/null)"; rc="$(cat "$NET/$run.rc" 2>/dev/null)"
  req="$(awk '{ n[$1]++ } END { printf "census=%d sentry=%d", n["census"], n["sentry"] }' "$NET/$run.requests" 2>/dev/null)"
  for m in "$@"; do [[ "$out" == *"$m"* ]] || ok=0; done
  if [[ "$rc" == "$wrc" && "$req" == "$wreq" && "$ok" -eq 1 ]]; then pass "$label ($req)"; else fail "$label (want rc=$wrc $wreq naming '$*'; got rc=$rc $req)" "$out"; fi
}
# cgnet_mut <run> <census-mode> <sentry-mode> <from> <to>: the same run on a mutated library.
cgnet_mut() {
  local lib="$NET/$1.tree/tests/scripts/lib/bastion-host-replace-gate.sh"
  cg_tree "$NET/$1.tree" "$4" "$5" || return 0   # no output files: cgnetm says the mutation did not land
  cgnet_run "$1" "$2" "$3" "$lib"
}
# cgnetm <label> <run> <row-fn> <mutant-rc> <mutant-requests> <mutant-substring>: the row FAILS on the mutant's run, and
# the mutant did exactly the named wrong thing.
cgnetm() {
  local label="$1" run="$2" row="$3" r s
  shift 3
  cases=$((cases + 1))
  if [[ ! -f "$NET/$run.rc" ]]; then fail "$label (the mutation did not land)"; return; fi
  r="$(passes=0; fails=0; "$row" "$run" >/dev/null 2>&1; printf '%s %s' "$passes" "$fails")"
  s="$(passes=0; fails=0; cgnet x "$run" "$@" >/dev/null 2>&1; printf '%s %s' "$passes" "$fails")"
  if [[ "$r" == "0 1" && "$s" == "1 0" ]]; then pass "$label (rc=$1 $2)"
  else fail "$label (row passes/fails=$r, signature=$s)" "$(cat "$NET/$run.out" "$NET/$run.requests" 2>/dev/null)"; fi
}
NET_PASS="PASS — bastion holds no live connector (the one live connector started more than 120 s before its last send)"
r_n1c() { cgnet "F8-N1 census: 503 then 200 is retried once and judged" "$1" 0 "census=2 sentry=2" "$NET_PASS"; }
r_n1s() { cgnet "F8-N1 sentry: 503 then 200 is retried once and judged" "$1" 0 "census=1 sentry=3" "$NET_PASS"; }
r_n2c() { cgnet "F8-N2 census: a persistent 503 with a valid body refuses after three requests" "$1" 1 "census=3 sentry=0" "CENSUS UNREADABLE" "cause=http_503 client_rc=0 (curl retries, up to twice"; }
r_n2s() { cgnet "F8-N2 sentry: a persistent 503 with a valid body refuses after three requests" "$1" 1 "census=1 sentry=3" "BASTION ID UNREAD" "cause=http_503"; }
r_n3c() { cgnet "F8-N3 census: a 200 with a cut body refuses after exactly one request" "$1" 1 "census=1 sentry=0" "CENSUS UNREADABLE" "(http=200," "cause=http_200 client_rc=18"; }
r_n3s() { cgnet "F8-N3 sentry: a 200 with a cut body refuses after exactly one request" "$1" 1 "census=1 sentry=1" "cause=http_200_or_no_data_array client_rc=18" "BASTION ID UNREAD" "the body was cut"; }
r_n4() { cgnet "F8-N4 must-PASS: a first 200 is never asked for again: one census request, and one for each of the two Sentry questions" "$1" 0 "census=1 sentry=2" "$NET_PASS"; }
cgnet_run n1c flap ok; cgnet_run n1s ok flap
cgnet_run n2c down ok; cgnet_run n2s ok down
cgnet_run n3c cut ok;  cgnet_run n3s ok cut
cgnet_run ok ok ok
# --max-time bounds each attempt (--retry-max-time only the start of the last): dropped or changed, the anchor does not land.
NC='--max-time 20 --retry 2 --retry-max-time 60 -o "$out"'; NS='--max-time 20 --retry 2 --retry-max-time 60 -o "$tmp"'
cgnet_mut m1c flap ok "$NC" "${NC/--retry 2 /}"
cgnet_mut m1s ok flap "$NS" "${NS/--retry 2 /}"
cgnet_mut m2c cut ok "$NC" "--retry-all-errors $NC"
cgnet_mut m2s ok cut "$NS" "--retry-all-errors $NS"
cgnet_mut m3c down ok '  if [[ "$code" != 200 ]]; then echo' $'  code=200\n  if [[ "$code" != 200 ]]; then echo'
NS_CODE='  if [[ "$code" != 200 ]] || ! jq -e '"'.data | arrays'"' < "$tmp" >/dev/null 2>&1; then'
cgnet_mut m3s ok down "$NS_CODE" "${NS_CODE/'[[ "$code" != 200 ]] || '/}"
wait "${CG_NET_PIDS[@]}"
kill "$CG_SRV_PID" 2>/dev/null; wait "$CG_SRV_PID" 2>/dev/null; CG_SRV_PID=""
r_n1c n1c; r_n1s n1s; r_n2c n2c; r_n2s n2s; r_n3c n3c; r_n3s n3s; r_n4 ok
cgnetm "F8-N-M1 census: --retry 2 removed is caught (one request, refused)" m1c r_n1c 1 "census=1 sentry=0" "CENSUS UNREADABLE" "cause=http_503"
cgnetm "F8-N-M1 sentry: --retry 2 removed is caught (one request, refused)" m1s r_n1s 1 "census=1 sentry=1" "BASTION ID UNREAD" "cause=http_503"
cgnetm "F8-N-M2 census: --retry-all-errors is caught (the cut body asked for three times)" m2c r_n3c 1 "census=3 sentry=0" "CENSUS UNREADABLE"
cgnetm "F8-N-M2 sentry: --retry-all-errors is caught (the cut body asked for three times)" m2s r_n3s 1 "census=1 sentry=3" "BASTION ID UNREAD"
cgnetm "F8-N-M3 census: an ignored status is caught (a persistent 503 passes)" m3c r_n2c 0 "census=3 sentry=2" "$NET_PASS"
cgnetm "F8-N-M3 sentry: an ignored status is caught (a persistent 503 passes)" m3s r_n2s 0 "census=1 sentry=6" "$NET_PASS"
# The .data shape check: a cut body is refused further down anyway, so only an object shows its removal.
if cg_tree "$WORK/cgdata" "$NS_CODE" '  if [[ "$code" != 200 ]]; then'; then
  cg_data_mut() { source "$WORK/cgdata/tests/scripts/lib/bastion-host-replace-gate.sh" >/dev/null 2>&1; r_f8r12; }
  cg_data_sig() { source "$WORK/cgdata/tests/scripts/lib/bastion-host-replace-gate.sh" >/dev/null 2>&1; cgread "x" "none" 0 200 '{"data":{}}' "$PIN"; }
  cg_flip "F8-N-M4 the Sentry read's .data array check removed is caught by F8-R12: the mutant answers none" cg_data_mut cg_data_sig
else cases=$((cases + 1)); fail "F8-N-M4 (the mutation did not land)"; fi

# ── The route sweep (Guard 4 assembly; mutation 4): every workflow job that replaces hcloud_server.bastion or a
# var.web_hosts server (hcloud_server.web[...]) calls bastion_connector_guard_live, or runs the library as the command
# `bash <lib> connector-guard ...` (the web route's form), BEFORE its terraform apply (an earlier
# step, or an earlier line of the same step; an apply is a run: line that starts with `terraform apply`).
# A -replace on a run: line (or the replace_args=(-replace=...) form) is what "replaces" means; prose that quotes one
# (an echo, a comment) is not a replace. Run over <root>/.github/workflows.
cg_sweep() {
  python3 -I - "$1" <<'PY'
import glob, os, re, sys, yaml
root = sys.argv[1]
rep = re.compile(r'''^\s*(?:replace_args=\(\s*)?-replace[= ]["']?hcloud_server\.(?:bastion\b|web\[)''')
call = re.compile(r'''^\s*(?:if\s+!\s+)?(?:bastion_connector_guard_live\s|bash\s+["']?\S*/tests/scripts/lib/bastion-host-replace-gate\.sh["']?\s+connector-guard\s)''')
apply_ = re.compile(r'^\s*terraform\s+apply\b')
n, bad = 0, []
files = sorted(glob.glob(os.path.join(root, ".github/workflows/*.yml")) + glob.glob(os.path.join(root, ".github/workflows/*.yaml")))
for f in files:
    d = yaml.safe_load(open(f)) or {}
    for jn, j in (d.get("jobs") or {}).items():
        steps = [s for s in (j.get("steps") or []) if isinstance(s, dict)]
        runs = [[l for l in (s.get("run") or "").splitlines() if not l.lstrip().startswith("#")] for s in steps]
        if not any(rep.search(l) for r in runs for l in r):
            continue
        n += 1
        ci = [(i, k) for i, r in enumerate(runs) for k, l in enumerate(r) if call.search(l)]
        ai = [(i, k) for i, r in enumerate(runs) for k, l in enumerate(r) if apply_.search(l)]
        if not ci or (ai and min(ci) >= min(ai)):
            bad.append(f"{os.path.basename(f)}:{jn}")
print(f"replacing_jobs={n} files={len(files)}")
for b in bad:
    print(f"MISSING {b}")
PY
}
cases=$((cases + 1))
o="$(cg_sweep "$ROOT" 2>&1)"
nj="$(sed -n 's/^replacing_jobs=\([0-9]*\) .*/\1/p' <<<"$o")"
if [[ "${nj:-0}" -ge 2 && "$o" != *MISSING* && "$o" == *"files="* ]]; then pass "F8-S1 the live tree: ${nj} replacing jobs (bastion-host-replace, web_host_replace), each calls the guard before its apply"
else fail "F8-S1 the route sweep over the live tree" "$o"; fi
SW="$WORK/sweep"; mkdir -p "$SW/a/.github/workflows" "$SW/b/.github/workflows" "$SW/c/.github/workflows" "$SW/d/.github/workflows"
cat > "$SW/a/.github/workflows/new-web-replace.yml" <<'YML'
on: workflow_dispatch
jobs:
  replace_web3:
    runs-on: ubuntu-24.04
    steps:
      - run: |
          echo "never run terraform apply -replace=hcloud_server.web here"
          terraform plan -out=tfplan \
            -replace="hcloud_server.web[\"web-3\"]"
      - run: terraform apply tfplan
YML
sed 's#          echo "never run#          if ! bastion_connector_guard_live web-3 -; then exit 1; fi\n          echo "never run#' "$SW/a/.github/workflows/new-web-replace.yml" > "$SW/b/.github/workflows/new-web-replace.yml"
python3 -I - "$SW/a/.github/workflows/new-web-replace.yml" "$SW/c/.github/workflows/new-web-replace.yml" <<'PY'
import sys
t = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(t.replace("      - run: terraform apply tfplan\n", "      - run: terraform apply tfplan\n      - run: bastion_connector_guard_live web-3 -\n"))
PY
python3 -I - "$ROOT/.github/workflows/bastion-host-replace.yml" "$SW/d/.github/workflows/bastion-host-replace.yml" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(re.sub(r"(?m)^(\s*)if ! bastion_connector_guard_live ", r"\1if ! true_no_guard ", t))
PY
python3 -I - "$ROOT/.github/workflows/apply-web-platform-infra.yml" "$SW/e/.github/workflows/apply-web-platform-infra.yml" <<'PY'
import os, re, sys
t = open(sys.argv[1]).read()
t, k = re.subn(r'(?m)^(\s*)if ! bash "\$\{GITHUB_WORKSPACE\}/tests/scripts/lib/bastion-host-replace-gate\.sh" connector-guard ', r'\1if ! true_no_guard ', t)
os.makedirs(os.path.dirname(sys.argv[2]), exist_ok=True); open(sys.argv[2], "w").write(t if k == 1 else "")
PY
swrow() { # <label> <root> <want: MISSING-substring | clean>
  local o; cases=$((cases + 1)); o="$(cg_sweep "$2" 2>&1)"
  if [[ "$3" == clean && "$o" == *"replacing_jobs=1 "* && "$o" != *MISSING* ]] || [[ "$3" != clean && "$o" == *"MISSING $3"* ]]; then pass "$1"; else fail "$1" "$o"; fi
}
swrow "F8-S2 a new workflow that replaces a web host without the call is caught [G4 mutation 4]" "$SW/a" "new-web-replace.yml:replace_web3"
swrow "F8-S3 control: the same workflow with the call before its apply is clean" "$SW/b" clean
swrow "F8-S4 a call AFTER the apply step does not count" "$SW/c" "new-web-replace.yml:replace_web3"
swrow "F8-S5 the bastion route with its call removed is caught (the replace_args=(-replace=...) form is seen)" "$SW/d" "bastion-host-replace.yml:bastion_host_replace"
swrow "F8-S6 the web route with its command-form call removed is caught" "$SW/e" "apply-web-platform-infra.yml:web_host_replace"
# The command entry point (the web route's form): it dispatches to the live guard, and nothing else.
cases=$((cases + 1)); o="$(bash "$GATE" connector-guard bastion none 2>&1)"; rc=$?
if [[ "$rc" -eq 0 && "$o" == *"PASS — pin none (recovery)"* ]]; then pass "F8-E1 bash <lib> connector-guard bastion none: the recovery PASS, rc 0"; else fail "F8-E1 rc=$rc" "$o"; fi
cases=$((cases + 1)); o="$(bash "$GATE" connector-guard web-x - 2>&1)"; rc=$?
if [[ "$rc" -eq 1 && "$o" == *"argument malformed"* && "$o" == *"NOTHING HAS BEEN DESTROYED"* ]]; then pass "F8-E2 bash <lib> connector-guard with a malformed target refuses, rc 1"; else fail "F8-E2 rc=$rc" "$o"; fi
cases=$((cases + 1)); o="$(bash "$GATE" connector-guardx bastion none 2>&1)"; rc=$?
if [[ "$rc" -eq 2 && "$o" == *usage:* && "$o" != *PASS* ]]; then pass "F8-E3 bash <lib> <any other word>: usage, rc 2, no guard run"; else fail "F8-E3 rc=$rc" "$o"; fi

# ── The plan guard (#13894 review, ruling E): `connector-guard-plan <saved-plan>` on every saved-plan apply ─────────
echo "F8 plan guard: bastion_connector_guard_plan"
PG="$WORK/pg"; mkdir -p "$PG/bin" "$PG/run"; : > "$PG/run/tfplan"
cat > "$PG/bin/terraform" <<'SH'
#!/usr/bin/env bash
printf 'terraform %s\n' "$*" >> "$PG_LOG"
if [[ "$*" == "show -json tfplan" ]]; then [[ "${PG_SHOW_RC:-0}" -eq 0 ]] || exit "$PG_SHOW_RC"; cat "$PG_JSON"; exit 0; fi
exit 97
SH
# The curl and doppler shims are one quoted-heredoc template (the scanner reads a `$VAR` inside a printf string on a
# redirect line as the write's operand); each logs its own basename and refuses with 97.
cat > "$PG/bin/curl" <<'SH'
#!/usr/bin/env bash
printf '%s %s\n' "${0##*/}" "$*" >> "$PG_LOG"; exit 97
SH
cp "$PG/bin/curl" "$PG/bin/doppler"; chmod +x "$PG/bin/"*
pg_rc() { # <name> <hcloud_server rows as JSON objects, comma-joined> -> the plan JSON's path (named: $( ) runs in a subshell)
  assert_fixture_dir "$PG"
  local f="$PG/plan-$1.json"; printf '{"format_version":"1.2","resource_changes":[%s]}' "$2" > "$f"; printf '%s' "$f"
}
pg_srv() { # <name> <index|-> <actions-json> <before-id|null> [module]
  local idx="" mod="" b="null"
  [[ "$2" == - ]] || idx=",\"index\":\"$2\""
  [[ -z "${5:-}" ]] || mod=",\"module_address\":\"$5\""
  [[ "$4" == null ]] || b="{\"id\":\"$4\"}"
  printf '{"address":"%s","mode":"managed","type":"hcloud_server","name":"%s"%s%s,"change":{"actions":%s,"before":%s}}' "${5:+$5.}hcloud_server.$1" "$1" "$idx" "$mod" "$3" "$b"
}
# pgcmd <json> [args...]: the command form, PATH-stubbed, CF_API_TOKEN/SENTRY_ACTIONS_RO_TOKEN/HCLOUD_TOKEN unset.
pgcmd() {
  local j="$1"; shift
  : > "$PG/log"
  out="$(cd "$PG/run" && env -u CF_API_TOKEN -u SENTRY_ACTIONS_RO_TOKEN -u HCLOUD_TOKEN -u TUNNEL_ID -u TUNNEL_ACCOUNT_ID \
    PG_LOG="$PG/log" PG_JSON="$j" PATH="$PG/bin:$PATH" bash "$GATE" connector-guard-plan "$@" 2>&1)"; rc=$?
  reads="$(grep -vcx 'terraform show -json tfplan' "$PG/log")"
}
prow() { # <label> <want-rc> <substring> <want-reads: n|any>
  cases=$((cases + 1))
  if [[ "$rc" -eq "$2" && "$out" == *"$3"* && ( "$4" == any || "$reads" == "$4" ) ]]; then pass "$1"; else fail "$1 (rc=$rc reads=$reads)" "$out | $(tr '\n' ' ' < "$PG/log")"; fi
}
J_NONE="$(pg_rc none "$(pg_srv git_data - '["delete","create"]' 9)")"
pgcmd "$J_NONE" tfplan
prow "F8-P1 a plan deleting no bastion or web server passes with zero reads and no credential (only terraform show)" 0 "PASS — tfplan deletes no bastion or web server; nothing was read." 0
J_EMPTY="$(pg_rc empty "")"
pgcmd "$J_EMPTY" tfplan
prow "F8-P2 an empty resource_changes array passes with zero reads" 0 "deletes no bastion or web server" 0
PG_SHOW_RC=1 pgcmd "$J_NONE" tfplan
prow "F8-P3 terraform show failing refuses (an unreadable plan is never no-deletes)" 1 "terraform show -json tfplan failed" 0
J_NORC="$PG/norc.json"; printf '{"format_version":"1.2","planned_values":{}}' > "$J_NORC"
pgcmd "$J_NORC" tfplan
prow "F8-P4 a plan JSON without a resource_changes array refuses" 1 "no resource_changes array" 0
J_W2="$(pg_rc w2 "$(pg_srv web web-2 '["create","delete"]' 7)")"
pgcmd "$J_W2" tfplan
prow "F8-P5 a web-2 replace (create-before-destroy) is a candidate and reads the census; unreadable refuses" 1 "CENSUS UNREADABLE" any
cases=$((cases + 1)); if [[ "$out" == *"deletes 1 connector-holder candidate(s): web-2"* && "$reads" -ge 1 ]]; then pass "F8-P6 the candidate line names web-2 and a read was attempted"; else fail "F8-P6" "$out"; fi
J_W3D="$(pg_rc w3d "$(pg_srv web web-3 '["delete"]' 8)")"
pgcmd "$J_W3D" tfplan
prow "F8-P7 a delete-only web-3 is a candidate" 1 "candidate(s): web-3" any
J_BNULL="$(pg_rc bnull "$(pg_srv bastion - '["delete","create"]' null)")"
pgcmd "$J_BNULL" tfplan
prow "F8-P8 a bastion delete without change.before.id refuses (a delete is never the none recovery)" 1 "without a server id in change.before" 0
J_WX="$(pg_rc wx "$(pg_srv web web-x '["delete"]' 8)")"
pgcmd "$J_WX" tfplan
prow "F8-P9 a deleted web key that is not web-<n> refuses" 1 "is not web-<n>: [web-x -]" 0
J_WNI="$(pg_rc wni "$(pg_srv web - '["delete"]' 8)")"
pgcmd "$J_WNI" tfplan
prow "F8-P10 a deleted hcloud_server.web without an index refuses" 1 "is not web-<n>" 0
J_UPD="$(pg_rc upd "$(pg_srv web web-2 '["update"]' 7),$(pg_srv bastion - '["no-op"]' 4242)")"
pgcmd "$J_UPD" tfplan
prow "F8-P11 an in-place update or a no-op of a holder host is not a delete: zero reads" 0 "deletes no bastion or web server" 0
pgcmd "$J_NONE"
prow "F8-P12 no plan argument refuses" 1 "argument malformed: one saved plan file." 0
pgcmd "$J_NONE" tfplan extra
prow "F8-P13 two arguments refuse" 1 "argument malformed" 0
pgcmd "$J_NONE" -json
prow "F8-P14 an option-shaped argument refuses (never handed to terraform as a flag)" 1 "argument malformed" 0
pgcmd "$J_NONE" tfplan-absent
prow "F8-P15 a plan that is not a file here refuses" 1 "is not a file here" 0
# The targets and the census-once fan-out, sourced with the reads stubbed.
pgsrc() { # <json> <census-code> <census-body> -> out: the guard's output plus CENSUS/JUDGE call lines
  local j="$1" c="$2" b="$3"
  out="$( cd "$PG/run" && source "$GATE" && PATH="$PG/bin:$PATH" && PG_LOG="$PG/log" && PG_JSON="$j" && export PG_LOG PG_JSON &&
    date() { echo "CLOCK" >&2; [[ "$*" == +%s ]] && echo 1800000000; } &&
    _bhrg_cg_census() { printf '%s' "$b" > "$1"; echo "CENSUS" >&2; echo "$c"; } &&
    _bhrg_cg_judge() { echo "JUDGE $2 $3 code=$4 epoch=${6:-missing}"; [[ "${PG_JUDGE_RC:-0}" -eq 0 ]]; } &&
    bastion_connector_guard_plan tfplan 2>&1 )"; rc=$?
}
J_MODB="$(pg_rc modb "$(pg_srv bastion - '["delete"]' 4242 module.edge)")"
cases=$((cases + 1)); o="$( (source "$GATE" && bastion_connector_plan_targets "$J_MODB") 2>&1)"
if [[ "$o" == "bastion 4242" ]]; then pass "F8-P16 a module-prefixed hcloud_server.bastion delete is a candidate, pinned to change.before.id"; else fail "F8-P16" "$o"; fi
r_f8p22() { # a planned holder host whose actions are absent: unknown, never "not deleted"
  local o rc
  cases=$((cases + 1)); printf '{"resource_changes":[{"mode":"managed","type":"hcloud_server","name":"bastion","change":{"before":{"id":4242}}}]}' > "$WORK/noactions.json"
  o="$(bastion_connector_plan_targets "$WORK/noactions.json" 2>&1)"; rc=$?
  if [[ "$rc" -eq 1 && "$o" == *"its deletes are unknown"* ]]; then pass "F8-P22 a planned bastion server without actions refuses"; else fail "F8-P22 rc=$rc" "$o"; fi
}
r_f8p22
cgmrow "G4-M35 a planned host without actions read as not deleted" \
  'if (.change.actions | type) != "array" then error("no actions") else . end' '.change.actions //= []' r_f8p22
pgsrc "$J_W2" 200 "$C_WB"
cases=$((cases + 1)); if [[ "$rc" -eq 0 && "$(grep -c '^CENSUS$' <<<"$out")" -eq 1 && "$(grep -c '^JUDGE ' <<<"$out")" -eq 1 && "$out" == *"JUDGE web-2 - code=200 epoch=1800000000"* && "$(grep -xE 'CLOCK|CENSUS' <<<"$out" | paste -sd'|')" == "CLOCK|CENSUS" ]]; then pass "F8-P17 one candidate: the clock, then the census once, then the host judged once as web-2 - with that time"; else fail "F8-P17 rc=$rc" "$out"; fi
PG_JUDGE_RC=1 pgsrc "$J_W2" 200 "$C_W"
cases=$((cases + 1)); if [[ "$rc" -eq 1 ]]; then pass "F8-P18 a refusing judge refuses the plan"; else fail "F8-P18 rc=$rc" "$out"; fi
J_TWO="$(pg_rc two "$(pg_srv bastion - '["delete","create"]' 4242),$(pg_srv web web-2 '["create","delete"]' 7)")"
pgsrc "$J_TWO" 200 "$C_WB"
cases=$((cases + 1)); if [[ "$rc" -eq 1 && "$out" == *"MULTIPLE HOLDER DELETES"* && "$(grep -c '^CENSUS$' <<<"$out")" -eq 1 && "$(grep -c '^JUDGE ' <<<"$out")" -eq 0 ]]; then pass "F8-P19 two candidates while connectors are live refuse (each alone would pass as not the only live), census read once"; else fail "F8-P19 rc=$rc" "$out"; fi
pgsrc "$J_TWO" 200 "$C_0"
cases=$((cases + 1)); if [[ "$rc" -eq 0 && "$(grep -c '^CENSUS$' <<<"$out")" -eq 1 && "$out" == *"JUDGE bastion 4242 code=200"* && "$out" == *"JUDGE web-2 - code=200"* ]]; then pass "F8-P20 two candidates with no live connector: census once, each judged against it"; else fail "F8-P20 rc=$rc" "$out"; fi
PG_JUDGE_RC=0 pgsrc "$J_TWO" 000 ""
cases=$((cases + 1)); if [[ "$out" != *MULTIPLE* && "$(grep -c '^JUDGE ' <<<"$out")" -eq 2 ]]; then pass "F8-P21 two candidates and an unreadable census: each host is judged (the judge refuses CENSUS UNREADABLE), never MULTIPLE"; else fail "F8-P21 rc=$rc" "$out"; fi
# Executed rows (ruling E): the workflow lines themselves, run under stubs.
pg_wf_lines() { # <workflow> <job> <marker> <python-selector> -> the selected run-text lines of the one step holding <marker>
  python3 -I - "$ROOT/.github/workflows/$1" "$2" "$3" "$4" <<'PY'
import sys, yaml
f, job, marker, sel = sys.argv[1:]
steps = [s for s in yaml.safe_load(open(f))["jobs"][job]["steps"] if marker in (s.get("run") or "")]
if len(steps) != 1: sys.exit("want one step holding the marker, got %d" % len(steps))
L = steps[0]["run"].splitlines()
exec(sel)
PY
}
PGLINE="$(pg_wf_lines apply-web-platform-infra.yml apply 'terraform apply -auto-approve -input=false tfplan' 'g=[l.strip() for l in L if "connector-guard-plan" in l and not l.strip().startswith("#")]; assert len(g)==1, g; print(g[0])')"
cases=$((cases + 1))
if [[ "$PGLINE" == 'bash "${GITHUB_WORKSPACE}/tests/scripts/lib/bastion-host-replace-gate.sh" connector-guard-plan tfplan || exit 1' ]]; then pass "F8-X1 the per-merge apply step carries the pinned plan-guard line on its own plan"; else fail "F8-X1" "$PGLINE"; fi
pgexec() { # <json> <line> -> runs `<line>` then a REACHED marker, as the step would, stubbed
  : > "$PG/log"
  out="$(cd "$PG/run" && env -u CF_API_TOKEN -u SENTRY_ACTIONS_RO_TOKEN -u HCLOUD_TOKEN GITHUB_WORKSPACE="$ROOT" PG_LOG="$PG/log" PG_JSON="$1" PATH="$PG/bin:$PATH" \
    WEB_HOST_KEY=web-2 bash -c "set -euo pipefail; $2
echo REACHED_APPLY" 2>&1)"; rc=$?
  reads="$(grep -vcx 'terraform show -json tfplan' "$PG/log")"
}
pgexec "$J_NONE" "$PGLINE"
prow "F8-X2 executed: the per-merge step's guard line with no server delete reaches the apply, zero reads, no CF_API_TOKEN" 0 "REACHED_APPLY" 0
pgexec "$J_W2" "$PGLINE"
cases=$((cases + 1)); if [[ "$rc" -ne 0 && "$out" != *REACHED_APPLY* && "$out" == *"CENSUS UNREADABLE"* ]]; then pass "F8-X3 executed: a stubbed web-2 delete with a refusing guard stops the step before the apply"; else fail "F8-X3 rc=$rc" "$out"; fi
WRLINES="$(pg_wf_lines apply-web-platform-infra.yml web_host_replace 'connector-guard "${WEB_HOST_KEY}" -' 'i=[k for k,l in enumerate(L) if "connector-guard \"${WEB_HOST_KEY}\" -;" in l]; assert len(i)==1, i; j=next(k for k in range(i[0],len(L)) if L[k].strip()=="fi"); print("\n".join(l.strip() for l in L[i[0]:j+1]))')"
cases=$((cases + 1))
if [[ "$(head -1 <<<"$WRLINES")" == 'if ! bash "${GITHUB_WORKSPACE}/tests/scripts/lib/bastion-host-replace-gate.sh" connector-guard "${WEB_HOST_KEY}" -; then' && "$(tail -2 <<<"$WRLINES" | head -1)" == "exit 1" && "$WRLINES" != *"|| true"* ]]; then
  pass "F8-X4 the web route's F8 block: the pinned call with \${WEB_HOST_KEY} and -, its refusal exits 1"
else fail "F8-X4" "$WRLINES"; fi
pgexec "$J_NONE" "$WRLINES"
cases=$((cases + 1)); if [[ "$rc" -eq 1 && "$out" != *REACHED_APPLY* && "$out" == *"bastion_connector_guard: ABORT — CENSUS UNREADABLE"* && "$out" == *"web-host-replace F8 ABORTED"* ]]; then pass "F8-X5 executed: the web route's F8 block with WEB_HOST_KEY=web-2 and an unreadable census exits 1 before the apply"; else fail "F8-X5 rc=$rc" "$out"; fi

# (#13894 review, ruling A) The identity channel. The guard reads the connector id from the infra-only Sentry project
# _BHRG_ID_PROJECT names; that literal must be the project the Sentry root creates, and its DSN must stay out of every
# public surface: a sensitive output, read by name only in the main root's bastion-identity.tf, rendered by name only
# into bastion.tf's template map and once inside a connector block of bastion-cloud-init.yml, and absent from every
# workflow, Doppler-facing file and the app.
id_rows() { # <root> -> one "ok <label>" or "BAD <label>: <why>" line per check
  python3 -I - "$1" <<'PY'
import os, re, subprocess, sys
root = sys.argv[1]
def rd(p): return open(os.path.join(root, p)).read()
def strip(t): return "\n".join(l for l in t.splitlines() if not l.lstrip().startswith("#"))
lib = strip(rd("tests/scripts/lib/bastion-host-replace-gate.sh"))
sen = strip(rd("apps/web-platform/infra/sentry/connector-identity.tf"))
lit = re.findall(r'(?m)^_BHRG_ID_PROJECT=([a-z0-9-]+)$', lib)
blk = re.search(r'(?ms)^resource "sentry_project" "bastion_identity" \{\n(.*?)^\}', sen)
slug = re.findall(r'(?m)^\s*slug\s*=\s*"([a-z0-9-]+)"\s*$', blk.group(1)) if blk else []
print("ok I1 slug" if len(lit) == 1 and slug == lit else f"BAD I1 slug: lib={lit} sentry={slug}")
out = re.search(r'(?ms)^output "bastion_identity_dsn" \{\n(.*?)^\}', sen)
ok2 = bool(out) and re.search(r'(?m)^\s*sensitive\s*=\s*true\s*$', out.group(1)) and re.search(r'(?m)^\s*value\s*=\s*sentry_key\.bastion_identity\.dsn\["public"\]\s*$', out.group(1))
print("ok I2 output" if ok2 else "BAD I2 output: not a sensitive output of sentry_key.bastion_identity's public DSN")
files = subprocess.run(["git", "-C", root, "ls-files", "-z"], capture_output=True, check=True).stdout.decode().split("\0")
allow = {"apps/web-platform/infra/sentry/connector-identity.tf", "apps/web-platform/infra/bastion-identity.tf",
         "apps/web-platform/infra/bastion.tf", "apps/web-platform/infra/bastion-cloud-init.yml",
         "apps/web-platform/infra/tests/bastion-jump-locals.tftest.hcl", "tests/scripts/test-bastion-host-replace-gate.sh",
         # the suites that render the template (synthesized DSNs) or pin its key list
         "apps/web-platform/infra/bastion.test.sh", "apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh",
         "apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh",
         "plugins/soleur/test/terraform-target-parity.test.ts",
         # the stateless PR plan: an inert default for this output, a fixture root that reads it, and the check that keeps the default inert (#14331)
         "scripts/pr-stateless-plan.sh", "apps/web-platform/infra/pr-stateless-plan.test.sh",
         "apps/web-platform/infra/pr-plan-inert-tfvars.test.sh"}
name = re.compile(r'bastion_identity_dsn|SENTRY_ID_DSN|BASTION_IDENTITY_DSN', re.I)
stray = []
for f in files:
    if not f or f in allow or f.endswith(".md") or f in ("apps/web-platform/infra/bastion-connector.sh", "apps/web-platform/infra/bastion-connector.test.sh"):
        continue
    try: t = open(os.path.join(root, f), errors="ignore").read()
    except (IsADirectoryError, FileNotFoundError): continue
    if name.search(t): stray.append(f)
print("ok I3 confined" if not stray else f"BAD I3 confined: named outside the allowed files: {stray[:6]}")
tf = "\n".join(strip(rd(f"apps/web-platform/infra/{f}")) for f in ("bastion.tf", "bastion-identity.tf"))
print("ok I4 never unmarked" if not re.search(r'nonsensitive\([^)]*bastion_identity_dsn\b(?!_parts)', tf) else "BAD I4 never unmarked: nonsensitive() wraps the identity DSN")
ci = rd("apps/web-platform/infra/bastion-cloud-init.yml").splitlines()
depth, inside, hits = [], [], 0
for l in ci:
    m = re.match(r'^%\{ if (!?)bastion_tunnel_connector ~\}$', l)
    if m: depth.append(m.group(1) == ""); continue
    if re.match(r'^%\{ endif ~\}$', l) and depth: depth.pop(); continue
    if "${bastion_identity_dsn}" in l:
        hits += 1; inside.append(bool(depth) and depth[-1])
print("ok I5 rendered once, inside a connector-on block" if hits == 1 and all(inside) else f"BAD I5 rendered: {hits} occurrence(s), inside-on={inside}")
PY
}
o="$(id_rows "$ROOT" 2>&1)"
for k in "I1 slug" "I2 output" "I3 confined" "I4 never unmarked" "I5 rendered once, inside a connector-on block"; do
  cases=$((cases + 1))
  if grep -qxF "ok $k" <<<"$o"; then pass "F8-$k (the identity project, ruling A)"; else fail "F8-$k" "$o"; fi
done
# The checker sees each breach: a scratch tree with one edit per row must turn exactly that row BAD.
IDM="$WORK/idmut"
# The identity trees are git repositories: build them under the shared fixture git environment (GIT_* location
# variables swept, a ceiling at the tree root), so an inherited GIT_DIR cannot aim these writes at the caller's repo.
mkdir -p "$IDM" || harness "mkdir $IDM failed"
# shellcheck source=plugins/soleur/test/lib/git-fixture-env.sh
source "${ROOT}/plugins/soleur/test/lib/git-fixture-env.sh"
git_fixture_env "$IDM" || harness "git_fixture_env refused $IDM"
id_mut() { # <label> <file> <from> <to> <want-BAD-key>
  local d="$IDM/$((++IDN))" o; cases=$((cases + 1))
  mkdir -p "$d"; (cd "$ROOT" && cp --parents -t "$d" "${ID_FILES[@]}") || { fail "identity mutation tree: $1"; return; }
  git -C "$d" init -q && git -C "$d" add -A || { fail "identity mutation tree: $1"; return; }
  if [[ "$2" == NEW:* ]]; then mkdir -p "$(dirname "$d/${2#NEW:}")"; printf '%s\n' "$4" > "$d/${2#NEW:}"
  elif ! python3 -I - "$d/$2" "$3" "$4" <<'PY'
import sys
p, a, b = sys.argv[1:]
t = open(p).read()
if t.count(a) != 1: sys.exit(1)
open(p, "w").write(t.replace(a, b))
PY
  then fail "identity mutation did not land: $1"; return; fi
  git -C "$d" add -A || { fail "identity mutation tree: $1"; return; }
  o="$(id_rows "$d" 2>&1)"
  if grep -q "^BAD $5" <<<"$o"; then pass "identity mutation caught: $1"; else fail "identity mutation SURVIVED: $1" "$o"; fi
}
IDN=0
ID_FILES=(tests/scripts/lib/bastion-host-replace-gate.sh apps/web-platform/infra/sentry/connector-identity.tf
  apps/web-platform/infra/bastion.tf apps/web-platform/infra/bastion-identity.tf apps/web-platform/infra/bastion-cloud-init.yml)
cases=$((cases + 1)); o="$(id_rows "$ROOT" 2>&1)"
mkdir -p "$IDM/0"; (cd "$ROOT" && cp --parents -t "$IDM/0" "${ID_FILES[@]}") && git -C "$IDM/0" init -q && git -C "$IDM/0" add -A
if [[ "$(id_rows "$IDM/0" 2>&1 | grep -c '^ok ')" -eq 5 ]]; then pass "identity control: the five-file scratch tree is all ok"; else fail "identity control" "$(id_rows "$IDM/0" 2>&1)"; fi
id_mut "the guard's project literal changed" tests/scripts/lib/bastion-host-replace-gate.sh "_BHRG_ID_PROJECT=bastion-identity" "_BHRG_ID_PROJECT=web-platform" "I1"
id_mut "the Sentry project's slug changed" apps/web-platform/infra/sentry/connector-identity.tf '  slug         = "bastion-identity"' '  slug         = "bastion-ident"' "I1"
id_mut "the output no longer sensitive" apps/web-platform/infra/sentry/connector-identity.tf "  sensitive   = true" "  sensitive   = false" "I2"
id_mut "a workflow names the identity DSN" "NEW:.github/workflows/leak.yml" - "env: { SENTRY_ID_DSN: x }" "I3"
id_mut "a NEXT_PUBLIC env names it" "NEW:apps/web-platform/.env.example" - "NEXT_PUBLIC_BASTION_IDENTITY_DSN=" "I3"
id_mut "nonsensitive() unwraps it" apps/web-platform/infra/bastion.tf "bastion_identity_dsn = local.bastion_tunnel_connector ? local.bastion_identity_dsn" "bastion_identity_dsn = local.bastion_tunnel_connector ? nonsensitive(local.bastion_identity_dsn)" "I4"
id_mut "rendered outside the connector block" apps/web-platform/infra/bastion-cloud-init.yml "      SENTRY_INGEST_HOST=\${sentry_ingest_host}" "      SENTRY_INGEST_HOST=\${sentry_ingest_host}
      ID=\${bastion_identity_dsn}" "I5"

# ── Gate mutations: one exact replacement in the gate or the common file, sourced from a scratch copy ──
# gmrow <label> <from> <to> <plan> <pin> <api> <msg>: the mutant must make that RED row FAIL through
# row() itself, while the mutant still passes the canonical replace (so the edit weakened one arm).
# gprow <label> <from> <to> <plan> <pin> <api>: the mutant must make a must-PASS row FAIL (an arm whose
# removal over-refuses, e.g. a dropped tostring comparing a number with a string).
gmut_target() {
  python3 - "$GATE" "$COMMON" "$1" <<'PY'
import sys
g, c, a = sys.argv[1:]
n = [open(f).read().count(a) for f in (g, c)]
if n == [1, 0]: print(g)
elif n == [0, 1]: print(c)
PY
}
GMUT=0
gmut_fn() { (source "$GMUT_DIR/bastion-host-replace-gate.sh" && bastion_host_replace_gate "$@"); }
gmut_build() { # <from> <to> -> sets GMUT_D (scratch dir) or returns 1 (did not land)
  local from="$1" to="$2" target
  GMUT=$((GMUT + 1)); GMUT_D="$WORK/gmut$GMUT"
  target=""
  [[ "$GATE_PRESENT" == 1 ]] && target="$(gmut_target "$from")"
  [[ -n "$target" ]] || return 1
  cg_mut "$target" "$WORK/gmut$GMUT.sh" "$from" "$to" || return 1
  if [[ "$target" == "$GATE" ]]; then scratch_gate "$GMUT_D" "$WORK/gmut$GMUT.sh"; else scratch_gate "$GMUT_D" "$GATE" "$WORK/gmut$GMUT.sh"; fi
  cp "$ROOT/tests/scripts/lib/bastion-resources.txt" "$GMUT_D/"
}
gmrow() {
  local label="$1" from="$2" to="$3" plan="$4" pin="$5" api="$6" msg="$7" r
  cases=$((cases + 1))
  if ! gmut_build "$from" "$to"; then fail "gate mutation did not land: $label"; return; fi
  r="$(GATE_FN=gmut_fn; GMUT_DIR="$GMUT_D"; passes=0; fails=0; row "$label" RED "$plan" "$pin" "$api" "$msg" >/dev/null; printf '%s %s' "$passes" "$fails")"
  scratch_run "$GMUT_D" "$R" "$PIN" "$A1"
  if [[ "$r" == "0 1" && "$rc" -eq 0 ]]; then pass "gate mutation caught: $label"; else fail "gate mutation SURVIVED: $label (row passes/fails=$r, mutant baseline rc=$rc)" "$out"; fi
}
gprow() {
  local label="$1" from="$2" to="$3" plan="$4" pin="$5" api="$6" r
  cases=$((cases + 1))
  if ! gmut_build "$from" "$to"; then fail "gate mutation did not land: $label"; return; fi
  r="$(GATE_FN=gmut_fn; GMUT_DIR="$GMUT_D"; passes=0; fails=0; row "$label" PASS "$plan" "$pin" "$api" >/dev/null; printf '%s %s' "$passes" "$fails")"
  if [[ "$r" == "0 1" ]]; then pass "gate mutation caught (over-refusal): $label"; else fail "gate mutation SURVIVED: $label (PASS row passes/fails=$r)"; fi
}
echo "Gate mutations"
gprow "M01 tostring dropped from the API-id comparison (a number never equals the string pin)" \
  '(.servers[0].id | tostring) == $pin' '.servers[0].id == $pin' "$R" "$PIN" "$A1"
gmrow "M02 the API count check dropped" 'if [[ "$n" -gt 1 ]]; then' 'if false; then' \
  "$R" "$PIN" "$(mk "$A1" '.servers += [.servers[0] | .id = '"$OTHER"']')" "refusing to guess"
gmrow "M03 the role check dropped" '.servers[0].labels.role == $r' 'true' \
  "$R" "$PIN" "$(mk "$A1" '.servers[0].labels.role = "web"')" "API ROLE MISMATCH"
gmrow "M04 the recovery arm's prior_state check dropped" 'if [[ "$prior_has" -ne 0 ]]; then' 'if false; then' \
  "$RECOVERY_PRIOR" none "$A0" "RECOVERY REFUSED"
gmrow "M05 the attachment re-binding check dropped" 'if [[ "$att_rebound" -ne 1 ]]; then' 'if false; then' \
  "$(mk "$R" "$SET"' set("hcloud_firewall_attachment.bastion"; .change.after.server_ids = ['"$PIN"'] | .change.after_unknown.server_ids = [false])')" "$PIN" "$A1" "ATTACHMENT NOT RE-BOUND"
gmrow "M06 the attachment's update/create entry widened to no-op" 'elif $a == $t then [["update"],["create"]]' \
  'elif $a == $t then [["update"],["create"],["no-op"]]' \
  "$(mk "$R" "$SET"' set("hcloud_firewall_attachment.bastion"; .change.actions = ["no-op"])')" "$PIN" "$A1" "ACTION NOT ALLOWED: hcloud_firewall_attachment.bastion"
gmrow "M07 the after.server_type check dropped" 'if [[ "$shape_type" -ne 1 ]]; then' 'if false; then' \
  "$(mk "$R" "$SET"' set("hcloud_server.bastion"; .change.after.server_type = "cx33")')" "$PIN" "$A1" "REPLACEMENT SHAPE: after.server_type"
gmrow "M08 the after.name check dropped" 'if [[ "$shape_name" -ne 1 ]]; then' 'if false; then' \
  "$(mk "$R" "$SET"' set("hcloud_server.bastion"; .change.after.name = "soleur-bastion-2")')" "$PIN" "$A1" "REPLACEMENT SHAPE: after.name"
gmrow "M09 the after.labels.role check dropped" 'if [[ "$shape_role" -ne 1 ]]; then' 'if false; then' \
  "$(mk "$R" "$SET"' set("hcloud_server.bastion"; .change.after.labels.role = "web")')" "$PIN" "$A1" "REPLACEMENT SHAPE: after.labels.role"
gmrow "M10 the NIC before pin dropped" 'if [[ "$nic_before_ok" -ne 1 ]]; then' 'if false; then' \
  "$(mk "$R" "$SET"' set("hcloud_server_network.bastion"; .change.before.server_id = '"$OTHER"')')" "$PIN" "$A1" "NIC BEFORE PIN"
gmrow "M11 the attachment before arm dropped" 'if [[ "$BGC_ATT_BEFORE_BAD" -ne 0 ]]; then' 'if false; then' \
  "$ATT_REP_LABELS" "$PIN" "$A1" "ATTACHMENT BEFORE LABEL BINDING"
gmrow "M12 the call into bastion-gate-common.sh deleted (R3b call-site row)" \
  '  bastion_gate_create_side_judge "$g" "$plan_json" || { _bhrg_abort "$g" "a shared create-side check refused (the line above)."; return 1; }' '  :' \
  "$(mk "$R" "$SET"' set("hcloud_server_network.bastion"; .change.after.ip = "10.0.1.71")')" "$PIN" "$A1" "does not pin the private IP"
gmrow "M13 the out-of-scope arm dropped" 'if [[ "$out_of_scope" -ne 0 ]]; then' 'if false; then' \
  "$(mk "$R" "$ADD add({address: \"hcloud_server.web[\\\"web-1\\\"]\", type: \"hcloud_server\", change: {actions: [\"delete\",\"create\"], before: {id: \"111\"}, after: {}, after_unknown: {}}})")" "$PIN" "$A1" "out-of-scope"
gmrow "M14 the pin = before.id leg of the identity dropped" ' and $pin == $b' '' \
  "$(mk "$R" "$SET"' set("hcloud_server.bastion"; .change.before.id = "'"$OTHER"'")')" "$PIN" "$A1" "IDENTITY MISMATCH"
gprow "M15 the pin not passed to the shared measure (the birth rule refuses every healthy bastion)" \
  'bastion_gate_create_side_measure "$g" "$plan_json" "$pin" ||' 'bastion_gate_create_side_measure "$g" "$plan_json" ||' "$R" "$PIN" "$A1"
gmrow "M16 the before.label_selectors leg dropped (Q-R1)" '              and (.change.before.label_selectors | . == null or . == [])
' '' "$ATT_REP_LABELS" "$PIN" "$A1" "ATTACHMENT BEFORE LABEL BINDING"
gmrow "M17 the both-keys-present leg dropped (Q-R1)" '              and (.change.before | has("server_ids") and has("label_selectors"))
' '' "$ATT_NO_SIDS" "$PIN" "$A1" "ATTACHMENT BEFORE UNREADABLE"
gmrow "M18 the canonical-ids leg dropped from the verdict" '              and (.change.before.server_ids | canonical_ids))) | not)]' '              )) | not)]' \
  "$ATT_STR_ID" "$PIN" "$A1" "ATTACHMENT BEFORE UNREADABLE"
gmrow "M28 canonical ids: the number type dropped" 'type == "number" and (tostring | test("\\A[1-9]' '(tostring | test("\\A[1-9]' \
  "$ATT_STR_ID" "$PIN" "$A1" "ATTACHMENT BEFORE UNREADABLE"
gmrow "M29 canonical ids: the digit shape dropped" 'type == "number" and (tostring | test("\\A[1-9][0-9]{0,11}\\z"))' 'type == "number"' \
  "$ATT_NEG_ID" "$PIN" "$A1" "ATTACHMENT BEFORE UNREADABLE"
gmrow "M30 the live binding arm dropped" 'if [[ "$fw_apply_to" -ne 0 && -n "$BGC_LIVE_PIN" ]]; then' 'if [[ -n "$BGC_LIVE_PIN" ]]; then fw_apply_to=0; fi; if false; then' \
  "$LIVE_OTHER" "$PIN" "$A1" "LIVE BINDING"
gmrow "M31 the live server compare dropped" '                          and (.server | tostring) == $pin' '' "$LIVE_OTHER" "$PIN" "$A1" "LIVE BINDING"
gmrow "M32 the live cardinality relaxed to at-least-one" '                     and length == 1' '                     and length >= 1' "$LIVE_TWO" "$PIN" "$A1" "LIVE BINDING"
gmrow "M33 the live label-selector check dropped" '                          and (.label_selector == "" or .label_selector == null)
' '' "$LIVE_PIN_LABEL" "$PIN" "$A1" "LIVE BINDING"
gmrow "M34 the live server number type dropped (replace)" '                          and (.server | type) == "number"
' '' "$LIVE_STRING" "$PIN" "$A1" "LIVE BINDING"
gmrow "M35 the live server number type dropped (recovery: the string none equals the pin)" '                          and (.server | type) == "number"
' '' "$LIVE_REC_NONE" none "$A0" "LIVE BINDING"
gmrow "M36 the live entry's key set dropped" ' and keys == ["label_selector", "server"]' '' "$LIVE_NO_LABEL" "$PIN" "$A1" "LIVE BINDING"
gmrow "M37 the unknown apply_to leg dropped" '                and ((.change.after_unknown.apply_to // false) | has_unknown | not)
' '' "$LIVE_UNKNOWN" "$PIN" "$A1" "LIVE BINDING"
gmrow "M38 the configuration apply_to leg dropped" '                and ($cfg | all(has("apply_to") | not))
' '' "$LIVE_CFG" "$PIN" "$A1" "LIVE BINDING"
gmrow "M39 a missing firewall configuration read as none set" '($cfg | length) == 1' '($cfg | length) <= 1' "$LIVE_NO_CFG" "$PIN" "$A1" "LIVE BINDING"
gmrow "M40 a null apply_to read as unbound" '(.change.after.apply_to | . == [] or' '(.change.after.apply_to | . == [] or . == null or' "$LIVE_NULL" "$PIN" "$A1" "LIVE BINDING"
gprow "M41 the empty live binding refused (every recovery)" '(.change.after.apply_to | . == [] or (type' '(.change.after.apply_to | (type' "$V" none "$A0"
gprow "M42 an empty label_selector refused (every healthy bastion)" '(.label_selector == "" or .label_selector == null)' '(.label_selector == null)' "$R" "$PIN" "$A1"
gmrow "M43 before.id printed raw" ' | if test("\\A[0-9]+\\z") then . else "<non-numeric>" end][0] // "none"' '][0] // "none"' \
  "$BEFORE_ID_JUNK" "$PIN" "$A1" "before.id=<non-numeric>"
gmrow "M19 the create's before==null leg dropped (Q-R2)" '(.change.actions == ["create"] and .change.before == null)' '(.change.actions == ["create"])' \
  "$ATT_CREATE_BEFORE" "$PIN" "$A1" "ATTACHMENT BEFORE UNREADABLE"
gmrow "M26 the before.firewall_id leg dropped (security P3)" ' and (.change.before.firewall_id as $b | $b == null or ($fw != null and ($b | tostring) == $fw))' '' \
  "$ATT_REP_FW" "$PIN" "$A1" "ATTACHMENT BEFORE FIREWALL"
gmrow "M27 the FIREWALL message folded into the generic one" '    elif [[ "$BGC_ATT_BEFORE_FW" -ne 0 ]]; then' '    elif false; then' \
  "$ATT_REP_FW" "$PIN" "$A1" "ATTACHMENT BEFORE FIREWALL"
gmrow "M20 the UNREADABLE message folded into the generic one" '    if [[ "$BGC_ATT_BEFORE_UNREADABLE" -ne 0 ]]; then' '    if false; then' \
  "$ATT_NO_SIDS" "$PIN" "$A1" "ATTACHMENT BEFORE UNREADABLE"
gmrow "M21 the LABEL BINDING message folded into the generic one" '    elif [[ "$BGC_ATT_BEFORE_LABELS" -ne 0 ]]; then' '    elif false; then' \
  "$ATT_REP_LABELS" "$PIN" "$A1" "ATTACHMENT BEFORE LABEL BINDING"
gmrow "M22 'listed exactly once' relaxed to 'listed at least once' (B5)" '| select(.address == $a)] | length) != 1) | $a ]' '| select(.address == $a)] | length) == 0) | $a ]' \
  "$KEY_TWICE" "$PIN" "$A1" "is not in the plan exactly once"
gmrow "M23 the [null] leg of the re-bind check dropped (B6)" ' and ((.change.after.server_ids? // null) == [null])' '' \
  "$ATT_KNOWN_OLD" "$PIN" "$A1" "ATTACHMENT NOT RE-BOUND"
gmrow "M24 the pin regex unbounded (B6)" '[0-9]{0,11}|none)$ ]]' '[0-9]*|none)$ ]]' "$R" 1234567890123 "$A1" "pin argument malformed"
gmrow "M25 the API id number-type check dropped (B6)" '(.servers[0].id | type) == "number" and ' '' "$R" "$PIN" "$API_ID_STRING" "API ID NOT NUMERIC"

gmrow "M44 the out-of-scope arm dropped (G2-2, heartbeat create, replace)" 'if [[ "$out_of_scope" -ne 0 ]]; then' 'if false; then' \
  "$HB_CREATE" "$PIN" "$A1" "out-of-scope change(s): betteruptime_heartbeat.bastion"
gmrow "M45 the out-of-scope arm dropped (G2-3, heartbeat update, replace)" 'if [[ "$out_of_scope" -ne 0 ]]; then' 'if false; then' \
  "$HB_UPDATE" "$PIN" "$A1" "out-of-scope change(s): betteruptime_heartbeat.bastion"
gmrow "M46 the out-of-scope arm dropped (G2-2, heartbeat create, recovery)" 'if [[ "$out_of_scope" -ne 0 ]]; then' 'if false; then' \
  "$HB_REC_CREATE" none "$A0" "out-of-scope change(s): betteruptime_heartbeat.bastion"
gmrow "M47 the out-of-scope arm dropped (G2-3, heartbeat update, recovery)" 'if [[ "$out_of_scope" -ne 0 ]]; then' 'if false; then' \
  "$HB_REC_UPDATE" none "$A0" "out-of-scope change(s): betteruptime_heartbeat.bastion"
gmrow "M48 the heartbeat exempted from the out-of-scope count" '    | select(IN(.address; $allow[]) | not)] | length' \
  '    | select(IN(.address; $allow[]) | not) | select(.address != "betteruptime_heartbeat.bastion")] | length' \
  "$HB_UPDATE" "$PIN" "$A1" "out-of-scope change(s): betteruptime_heartbeat.bastion"
gmrow "M49 the out-of-scope count stops at the first entry (G2-4)" 'out_of_scope=$(jq --argjson allow "$allow_json" '"'"'[.resource_changes[]' \
  'out_of_scope=$(jq --argjson allow "$allow_json" '"'"'[.resource_changes[0:1][]' "$HB_THEN_FOREIGN" "$PIN" "$A1" "out-of-scope change(s): hcloud_firewall.web"

# ── The key marker: no gate output any row captured carries a private_key_* value ──────────────
cases=$((cases + 1))
if [[ -s "$ALL_OUT" ]] && ! grep -qF "$MARK" "$ALL_OUT"; then pass "SYNTHETIC-KEY-MARKER (in private_key_openssh, _pem and _pem_pkcs8, and the heartbeat URL) appears in no captured gate output ($(wc -l < "$ALL_OUT") lines)"; else fail "SYNTHETIC-KEY-MARKER appears in captured gate output (or nothing was captured)"; fi
cases=$((cases + 1))
if jq -e '[.. | objects | to_entries[] | select(.key | startswith("private_key_")) | .value | strings | select(contains("'"$MARK"'"))] | length == 9' "$R" >/dev/null 2>&1 \
   && jq -e '[.prior_state | .. | objects | to_entries[] | select(.key | startswith("private_key_")) | .value | strings] | length == 3' "$R" >/dev/null 2>&1; then
  pass "the marker fixture holds all three private_key_* fields in change.before, change.after and prior_state (the masking jq finds them)"
else
  fail "the marker fixture holds all three private_key_* fields (the masking jq finds them)"
fi

# ── H1: the suite goes RED when the gate is replaced by `return 0` ──────────────────────────
echo "H1 (neutered gate)"
neutered() { echo "neutered: PASS"; return 0; }
# h1_replay <gate-fn>: every recorded RED row re-run against <gate-fn> -> "passes fails"
h1_replay() {
  ( GATE_FN="$1"; passes=0; fails=0
    for r in "${RED_ROWS[@]}"; do IFS='|' read -r l p pn a m <<<"$r"; row "$l" RED "$p" "$pn" "$a" "$m" >/dev/null; done
    printf '%s %s' "$passes" "$fails" )
}
# h1_ok <passes-fails>: the H1 verdict, every RED row failed and the floor is met.
h1_ok() { [[ "${#RED_ROWS[@]}" -ge "$MIN_RED" && "$1" == "0 ${#RED_ROWS[@]}" ]]; }
h1="$(h1_replay neutered)"
MIN_RED=110  # measured 2026-12-08 (#12867 J-a review D1: 112 -> 110, R10-4/R10-6 deleted with the host-key function); 2026-12-07 (#12867 J-a: 106 -> 112, the R10 rows; 2026-11-29 #13113: 102 -> 106, the Guard 2 heartbeat rows; 2026-11-28 round 3: 102, the live-binding rule; review: 58 -> 73, Q-R1/Q-R2/B5/B6; round 2: 76, the before.firewall_id rows): the literal RED-row count (H3), never derived from the table
cases=$((cases + 1))
if h1_ok "$h1"; then
  pass "H1: all ${#RED_ROWS[@]} RED rows fail against a neutered gate"
else
  fail "H1: RED rows=${#RED_ROWS[@]} (floor ${MIN_RED}), neutered-gate passes/fails=${h1}"
fi

# ── CONTROLS: every helper that owns a verdict must still be able to REJECT ─────────────────────
# Each is driven once with a must-fail input in a subshell (its counters unwind with it) and must report
# exactly one fail and no pass. A helper neutered to `pass` (or a message check reduced to rc) fails
# here. Reported by printf + exit 1, never through pass()/fail() (ADR-193).
control() { # <label> <helper> <args...>
  local label="$1" r; shift
  r="$( passes=0; fails=0; cases=0; "$@" >/dev/null 2>&1; printf '%s %s' "$passes" "$fails" )"
  if [[ "$r" != "0 1" ]]; then
    printf 'test-bastion-host-replace-gate: FAIL (CONTROL %s: the helper did not reject a must-fail input; passes/fails=%s)\n' "$label" "$r" >&2
    exit 1
  fi
}
control "row: an ABORT naming another message is not that row's ABORT" row "ctl" RED "$R" 0 "$A1" "IDENTITY MISMATCH"
control "row: RED wanted, the gate passed" row "ctl" RED "$R" "$PIN" "$A1"
control "row: PASS wanted, the gate refused" row "ctl" PASS "$R" 11111111 "$A1"
control "irow: wrong rc" irow "ctl" 0 "" "$PIN" "$A0" "$PIN"
control "irow: right rc, wrong message" irow "ctl" 1 "API ROLE MISMATCH" "$PIN" "$A0" "$PIN"
control "nrow: the wanted substring is absent" nrow "ctl" "expected_bastion_server_id=none" "$PIN" "$A1" 1
control "nrow: the forbidden substring is present" nrow "ctl" "next dispatch" "$PIN" "$A1" 1 "gh workflow run"
control "scratch_row: wrong rc" scratch_row "ctl" 1 "PASS" "$WORK/widelist" "$NEW_MEMBER_NOOP" "$PIN" "$A1"
control "scratch_row: right rc, wrong substring" scratch_row "ctl" 0 "NO-SUCH-SUBSTRING" "$WORK/widelist" "$NEW_MEMBER_NOOP" "$PIN" "$A1"
control "gmrow: a behaviour-identical mutant SURVIVES" gmrow "ctl" 'if [[ "$n" -gt 1 ]]; then' 'if [[ "$n" -gt 1 ]] ; then' \
  "$R" "$PIN" "$(mk "$A1" '.servers += [.servers[0] | .id = '"$OTHER"']')" "refusing to guess"
control "gmrow: a mutation that does not land" gmrow "ctl" 'NO SUCH GATE TEXT' 'x' "$R" "$PIN" "$A1" "IDENTITY MISMATCH"
control "cgrow: RED wanted, the guard passed" cgrow "ctl" RED "$SOLE" web-2 - 200 "$C_W" none
control "cgrow: PASS wanted, the guard refused" cgrow "ctl" PASS "inert" web-2 - 503 x none
control "cgrow: right verdict, wrong message" cgrow "ctl" RED "IDENTITY UNREADABLE" web-2 - 200 "$C_W" "$CID_B"
control "say: a wanted text is absent" say "ctl" "a b" "a" "c"
control "say: the wanted texts stand in another order" say "ctl" "a b" "b" "a"
control "say: a forbidden text is present" say "ctl" "a b" "a" '!b'
control "cgstate: wrong output" cgstate "ctl" off - "[$(srv "$PIN" running "$CR")]"
control "cgstate: right output, wrong cause" cgstate "ctl" - hetzner_read "[]"
control "cglive: the wanted calls differ" cglive "ctl" 0 "recovery" "census" bastion none
# cgread checks three things, so each has its own line.
control "cgread: a wanted URL substring is absent" cgread "ctl" "none" 0 200 '{"data":[]}' "$PIN" "NO-SUCH-URL-SUBSTRING"
control "cgread: wrong output" cgread "ctl" "unread" 0 200 '{"data":[]}' "$PIN"
CG_ERR="NO-SUCH-STDERR" control "cgread: a wanted stderr text is absent" cgread "ctl" "none" 0 200 '{"data":[]}' "$PIN"
control "cgread: wrong rc" cgread "ctl" "none" 1 200 '{"data":[]}' "$PIN"
control "idtrow: ok wanted, the timer fires too rarely" idtrow "ctl" ok ci "$IDT_SCHED" "${IDT_SCHED/=daily/=weekly}"
control "idtrow: a refusal for another reason" idtrow "ctl" "unknown period" ci "$IDT_SCHED" "${IDT_SCHED/=1h/=25h}"
control "strow: the host sends another stage" strow "ctl" "$WORK/stmut.sh"
CG_EV="$PIN $CID_W $((CG_NOW - 60))" control "cgsim: wrong rc" cgsim "ctl" 1 "holds no live connector" web-2 - "$CID_W"
CG_EV="$PIN $CID_W $((CG_NOW - 60))" control "cgsim: right verdict, wrong message" cgsim "ctl" 0 "NO-SUCH-SUBSTRING" web-2 - "$CID_W"
control "cgnet: a request too many" cgnet "ctl" ok 0 "census=1 sentry=3" "$NET_PASS"
control "cgnet: wrong rc" cgnet "ctl" ok 1 "census=1 sentry=2" "$NET_PASS"
control "cgnet: right verdict, wrong message" cgnet "ctl" ok 0 "census=1 sentry=2" "NO-SUCH-SUBSTRING"
control "cgnetm: a run on which the row still passes" cgnetm "ctl" ok r_n4 0 "census=1 sentry=2" "$NET_PASS"
control "cgnetm: the row fails, but not in the named way" cgnetm "ctl" ok r_n2c 0 "census=9 sentry=9" "$NET_PASS"
control "cg_flip: a mutant on which the row still passes" cg_flip "ctl" r_f8r12 r_f8r12
ctl_red() { fail "ctl"; }
control "cg_flip: the row fails, but not in the named way" cg_flip "ctl" ctl_red ctl_red
control "cgmrow: a behaviour-identical mutant SURVIVES" cgmrow "ctl" '  if [[ "$n" -ge 2 ]]; then' \
  '  if [[ "$n" -gt 1 ]]; then' r_f815 r_f830
control "swrow: a workflow without the call read as clean" swrow "ctl" "$SW/a" clean
control "gprow: a behaviour-identical mutant SURVIVES" gprow "ctl" '(.servers[0].id | tostring) == $pin' '(.servers[0].id | tostring) == ($pin)' "$R" "$PIN" "$A1"
if h1_ok "$(h1_replay "$GATE_FN")"; then
  printf 'test-bastion-host-replace-gate: FAIL (CONTROL H1: the predicate accepted a replay against the REAL gate, which keeps every RED row passing)\n' >&2
  exit 1
fi

echo
MIN_CASES=617  # measured 2027-01-01 (#14331 F12, review): 583 -> 617, F8-L46 to L54, F8-R20, F8-F11 to F14, five F8-R19 rows and G4-M69 to M74; 2027-01-01 (#14331 F12): 529 -> 583, F8-L34 to L45, F8-R19, F8-F1 to F10 with their message rows and G4-M51 to M68; 2026-12-29 (#12868 PR 1, #13918 V-4 to V-6): 492 -> 528, F8-R17, R18, L26 to L33, G4-M40 to M50 and the message rows; 2026-12-29 (#14823 review): +1 (F8-T1-M21); 2026-12-29 (review of #14902): 450 -> 492, F8-55 to F8-70, L24, L25, P22, G4-M25 to M39, less three duplicate rows; 2026-12-28 (#13918 limits 1 to 6): 383 -> 450, F8-37 to F8-54, L17 to L23, R13, R16, G4-M9 to M24 and their controls; 2026-12-27 (#13918 review): 367 -> 383, F8-L13, F8-L13-M1, F8-L14..L16, F8-T1-M10..M20; (#13918 items 1, 2, 7, 8b): 339 -> 367, F8-T1 and its 9 mutants, F8-T2 and its 3, F8-N1..N4 (7 rows) and 7 mutants, F8-R12, less F8-24 (the same call as F8-9); #13894 review round 2: 313 -> 339, F8-P1..P21 and F8-X1..X5 (ruling E, the plan guard and the executed rows); 300 -> 313, F8-I1..I5, the identity control and 7 identity mutations (ruling A); #13894 review: 280 -> 300, F8-O1 x3, F8-26..34, L9-L12, R11, G4-M6..M8; #12867 C-a: 223 -> 280, the F8 / Guard 4 rows (F8-1..25, L1-L8, R1-R10, G4-M1/M2/M3/M5, F8-H1, S1-S6, E1-E3); measured 2026-12-08 (#12867 J-a review D1: 233 -> 223, R10-4/R10-6, R10-T1..T6 and M50/M51 deleted); 2026-12-07 (#12867 J-a: 211 -> 233, the R10, TOCTOU re-check and DR-1 rows and M50/M51; 2026-11-29 #13113: 195 -> 211, the Guard 2 heartbeat rows and M44-M49; 2026-11-28 H3; round 3: 193, the live-binding rows and M28-M43; review: 121 -> 136, the Guard 2 grep rows moved to the workflow suite, Q-R1/Q-R2/B5/B6 rows and mutations added; round 2: 144, the before.firewall_id rows and M26/M27)
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'test-bastion-host-replace-gate: FAIL (only %d assertions ran; floor %d)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf 'test-bastion-host-replace-gate: FAIL (accounting: passes+fails=%d != cases=%d)\n' "$((passes + fails))" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'test-bastion-host-replace-gate: FAIL (%d of %d assertions failed)\n' "$fails" "$cases" >&2
  exit 1
fi
printf 'test-bastion-host-replace-gate: PASS (%d assertions, 0 failed)\n' "$cases"
