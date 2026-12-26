#!/usr/bin/env bash
# Test suite for tests/scripts/lib/web-host-birth-gate.sh (#6730).
#
# This gate is the INVERSE of web2-retire-gate.sh: retirement permits destroys and
# requires host_creates == 0; a BIRTH requires exactly one host create and permits
# no destroys at all. The two must never be graded against each other's allow-set —
# the retire gate's own header carries that warning, and this file is the sibling it
# was warning about.
#
# The property that actually protects production is the REJECT set. A birth gate that
# only proves "the happy plan passes" is worthless: the whole reason this job may
# create a host, when every other route HALTs, is that this gate refuses everything
# that is not the one requested host. So every arm below is a refusal, and each is
# mutation-proven in the mutation section at the end.

set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${DIR}/../.." && pwd)"
GATE="${ROOT}/tests/scripts/lib/web-host-birth-gate.sh"
# The mutation arms below source a COPY of the gate from $TMP. Since #6997 the gate
# resolves the shared preamble relative to ${BASH_SOURCE[0]}, which for that copy is $TMP —
# where plan-gate-preamble.sh does not exist. Pre-sourcing the real preamble in the same
# shell satisfies the gate's `declare -F` re-source guard, so the copy finds the functions
# already defined. Same shape as test-git-data-host-birth-gate.sh.
PREAMBLE="${ROOT}/tests/scripts/lib/plan-gate-preamble.sh"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

passes=0
fails=0
# INDEPENDENT CASE COUNTER (ADR-193 #2): incremented AT THE CALL SITE, never inside pass()/fail().
cases=0
# APPEND-ONLY TRANSCRIPT of every verdict (one "ok|name" / "FAIL|name" entry each).
LEDGER=()
# Every assertion name that ran, one per line. The HARNESS row at the end asserts the
# Guard 2 and REC cases are in this set, so deleting one of them reds the suite instead of
# silently shrinking it (the count floor alone cannot tell WHICH case went missing).
_names=""
pass() { passes=$((passes + 1)); LEDGER+=("ok|$1"); _names+="$1"$'\n'; printf '  ok   %s\n' "$1"; }
fail() {
  fails=$((fails + 1)); LEDGER+=("FAIL|$1"); _names+="$1"$'\n'
  printf '  FAIL %s\n' "$1"; printf '       rc=%s\n' "${2:-?}"; printf '       out=%s\n' "${3:-}"
}

# shellcheck source=/dev/null
source "$GATE"

# ── Fixture builder ───────────────────────────────────────────────────────────────
# Synthesizes a `terraform show -json`-shaped plan document. Fixtures are SYNTHESIZED,
# never captured from a real plan (cq-test-fixtures-synthesized-only) — a captured
# terraform-show-json embeds .variables verbatim including sensitive values.
#
# mk_plan <file> <json-array-of-resource_changes>
mk_plan() {
  local f="$1" changes="$2"
  printf '{"format_version":"1.2","resource_changes":%s}\n' "$changes" > "$f"
}

# rc_entry <address> <type> <actions-json>
rc_entry() {
  printf '{"address":%s,"type":%s,"change":{"actions":%s,"before":null,"after":{},"after_unknown":{}}}' \
    "$(printf '%s' "$1" | jq -R .)" "$(printf '%s' "$2" | jq -R .)" "$3"
}

# rc_noactions <address> <type>
#
# An entry with NO `.change.actions` key. Built through jq -R like its siblings rather
# than as an inline JSON literal: an inline literal has to escape the `["key"]` quotes
# through both the shell and printf, and getting that wrong yields a fixture that is
# malformed for a DIFFERENT reason than the one under test — which then "passes" the
# abort check while proving nothing about the shape guard.
rc_noactions() {
  printf '{"address":%s,"type":%s,"change":{"before":null,"after":{}}}' \
    "$(printf '%s' "$1" | jq -R .)" "$(printf '%s' "$2" | jq -R .)"
}

# rc_update <address> <type> <before-json> <after-json>
#
# An IN-PLACE update, the one action shape rc_entry cannot express: it hardcodes
# `before:null`, which is the create/delete edge. The reboot arm compares before
# against after on two named attributes, so it needs both sides populated.
rc_update() {
  printf '{"address":%s,"type":%s,"change":{"actions":["update"],"before":%s,"after":%s}}' \
    "$(printf '%s' "$1" | jq -R .)" "$(printf '%s' "$2" | jq -R .)" "$3" "$4"
}

# rc_volume <key> <actions-json> <format-json|ABSENT> [extra-after-json]
#
# A keyed hcloud_volume.workspaces entry in the shape the provider ACTUALLY serialises
# (learning 2026-09-14-the-birth-gate-refused-the-real-birth-...: `rc_entry`'s `after: {}`
# with no `after_unknown` is a claim about the producer nobody had checked).
#
# SHAPE SOURCE. Captured from an offline `terraform plan` + `terraform show -json` on a
# scratch root mirroring `hcloud_volume.workspaces` (hcloud provider 1.63.0, a 64-character
# dummy token — the provider validates length, not the token; nothing was applied and no
# network call was made), then rebuilt here with synthesized values only
# (cq-test-fixtures-synthesized-only). Two facts from that capture drive the gate:
#   - a volume with NO `format` in HCL still serialises `after.format = null` (the key is
#     PRESENT and null), so "no format" must mean null OR absent, never "key missing";
#   - API-assigned attributes appear ONLY as `true` leaves in `after_unknown`
#     (`id`, `linux_device`, `server_id`), never in `after`.
# <format-json> is `null`, a JSON string such as `"ext4"`, or the literal ABSENT (key
# omitted from `after`). The optional 4th arg is a JSON object merged into `after`.
rc_volume() {
  local key="$1" actions="$2" fmt="$3" extra="${4:-}"
  [[ -n "$extra" ]] || extra='{}'
  jq -cn --arg k "$key" --argjson actions "$actions" --arg fmt "$fmt" --argjson extra "$extra" '
    { address: "hcloud_volume.workspaces[\"\($k)\"]",
      mode: "managed", type: "hcloud_volume", name: "workspaces", index: $k,
      provider_name: "registry.terraform.io/hetznercloud/hcloud",
      change: {
        actions: $actions,
        before: (if ($actions | index("create")) then null else {} end),
        after: ({ automount: null, delete_protection: false,
                  labels: { app: "soleur-web-platform" },
                  location: "hel1", name: "soleur-web-platform-data-\($k)", size: 20 }
                + (if $fmt == "ABSENT" then {} else { format: ($fmt | fromjson) } end)
                + $extra),
        after_unknown: { id: true, labels: {}, linux_device: true, server_id: true },
        before_sensitive: false, after_sensitive: { labels: {} } } }'
}

# The canonical happy plan: exactly one web-2 server create, plus its non-server
# fan-out (network attachment, volume, volume attachment) which are creates too but
# are NOT hcloud_server and so do not count as host births. The volume is born RAW
# (`format: null`) — Guard 2 / ADR-143 R3 D2: a born-ext4 volume is refused.
happy_changes() {
  printf '[%s,%s,%s,%s]' \
    "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
    "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
    "$(rc_volume web-2 '["create"]' null)" \
    "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')"
}

check() {
  local name="$1" want_rc="$2" needle="$3" plan="$4" key="$5"
  local out rc
  cases=$((cases + 1))
  out="$(web_host_birth_gate "$plan" "$key" 2>&1)"; rc=$?
  if [[ "$rc" -eq "$want_rc" && "$out" == *"$needle"* ]]; then
    pass "$name"
  else
    fail "$name (want rc=$want_rc containing '$needle')" "$rc" "$out"
  fi
}

# ── INSTRUMENT SELF-TEST (ADR-193) ────────────────────────────────────────────────
_st_instrument() { # <helper-name> <must-fail-cmd> <must-pass-cmd>
  local h="$1" p0 f0 c0 l0 n0
  p0=$passes; f0=$fails; c0=$cases; l0=${#LEDGER[@]}; n0="$_names"
  eval "$2" >/dev/null 2>&1
  if [[ "$fails" -ne $((f0 + 1)) || "$passes" -ne "$p0" || "${#LEDGER[@]}" -ne $((l0 + 1)) || "${LEDGER[$l0]%%|*}" != "FAIL" ]]; then
    printf '[FATAL] instrument self-test: %s() did not record a FAIL (fail counter + ledger) for an input that must fail\n' "$h" >&2; exit 2
  fi
  eval "$3" >/dev/null 2>&1
  if [[ "$passes" -ne $((p0 + 1)) || "$fails" -ne $((f0 + 1)) || "${#LEDGER[@]}" -ne $((l0 + 2)) || "${LEDGER[$((l0 + 1))]%%|*}" != "ok" || "$cases" -ne $((c0 + 2)) ]]; then
    printf '[FATAL] instrument self-test: %s() did not record an ok (pass counter + ledger) for an input that must pass\n' "$h" >&2; exit 2
  fi
  passes=$p0; fails=$f0; cases=$c0; LEDGER=("${LEDGER[@]:0:$l0}"); _names="$n0"
}
mk_plan "$TMP/st-happy.json" "$(happy_changes)"
_st_instrument check \
  'check "self-test" 1 "PASS" "$TMP/st-happy.json" "web-2"' \
  'check "self-test" 0 "PASS" "$TMP/st-happy.json" "web-2"'

printf '\n=== web-host-birth-gate ===\n\n'

# ── The one plan that must PASS ───────────────────────────────────────────────────
mk_plan "$TMP/happy.json" "$(happy_changes)"
check "the requested host's scoped birth => PASS" 0 "PASS" "$TMP/happy.json" "web-2"
check "the PASS line names the host it authorized" 0 'web-2' "$TMP/happy.json" "web-2"

# ── REJECT: the server WITHOUT its private NIC — the literal #6416 shape ──────────
#
# THE ARM THIS FILE WAS MISSING. Every other assertion here is a PROHIBITION ("nothing
# forbidden happens"). A birth also needs a REQUIREMENT ("the necessary things happen"),
# and the allow-set cannot express one: it says the NIC is PERMITTED to change, never that
# it MUST. So the gate passed a plan creating the server and nothing else — a host with no
# private IP and, transiently, no firewall, which is #6416 verbatim, the exact failure this
# whole path exists to make impossible.
#
# It was caught by review, not by this suite, and the reason is instructive: a suite built
# entirely from "does the gate refuse bad plans?" cases cannot discover a missing
# requirement. The question that finds it is "what is the WORST plan the gate ACCEPTS?"
# The raw volume rides along so that the REQUIREMENT arm below stays the SOLE guard for this
# fixture (Guard 2 added a raw-volume requirement; without the volume it would be layered).
mk_plan "$TMP/no-nic.json" "$(printf '[%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_volume web-2 '["create"]' null)")"
check "the server with NO private NIC => ABORT (#6416)" 1 "hcloud_server_network" "$TMP/no-nic.json" "web-2"

# The volume ATTACHMENT is the same class, and its absence is the data-loss shape rather
# than the no-network one: cloud-init's /mnt/data mount is fail-open (`|| true` + `nofail`),
# so a host born with no attachment writes user worktrees to the ROOT DISK, serves happily,
# and loses every one of them the first time the real volume mounts over that path.
mk_plan "$TMP/no-attach.json" "$(printf '[%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')")"
check "the server with NO volume attachment => ABORT" 1 "hcloud_volume_attachment" "$TMP/no-attach.json" "web-2"

# Both required members present but the NIC is an UPDATE rather than a CREATE. A new server
# gets a new NIC by construction, so an update here means the plan is not the birth it
# claims to be — and a count-of-entries check would have accepted it.
mk_plan "$TMP/nic-not-create.json" "$(printf '[%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_update 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '{"ip":"10.0.1.11"}' '{"ip":"10.0.1.12"}')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')")"
check "a NIC that updates instead of creating => ABORT" 1 "hcloud_server_network" "$TMP/nic-not-create.json" "web-2"

# ── REJECT: zero creates ──────────────────────────────────────────────────────────
# A dispatch that asked for a birth and whose plan births nothing is either a no-op
# (the host already exists) or a mis-scoped -target set. Either way, applying it is
# not what was authorized.
mk_plan "$TMP/zero.json" "$(printf '[%s]' "$(rc_entry 'hcloud_volume.workspaces["web-2"]' 'hcloud_volume' '["create"]')")"
check "zero host creates => ABORT" 1 "no host" "$TMP/zero.json" "web-2"

# ── REJECT: two creates ───────────────────────────────────────────────────────────
# The -target set escaped its scope. Birthing two hosts on one authorization is
# exactly the unbounded-blast-radius case the HALT exists to prevent.
mk_plan "$TMP/two.json" "$(printf '[%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server.web["web-3"]' 'hcloud_server' '["create"]')")"
check "two host creates => ABORT" 1 "exactly 1" "$TMP/two.json" "web-2"

# ── REJECT: the wrong host ────────────────────────────────────────────────────────
# THE load-bearing arm. Counting creates is not enough — a plan that births exactly
# one host, but not the one the operator authorized, passes every count-based check.
# web-1 is the singleton behind app.soleur.ai; birthing it by accident is the total
# outage this whole gate exists to make impossible.
mk_plan "$TMP/wrong.json" "$(printf '[%s]' "$(rc_entry 'hcloud_server.web["web-1"]' 'hcloud_server' '["create"]')")"
check "a create of a DIFFERENT host than requested => ABORT" 1 "web-1" "$TMP/wrong.json" "web-2"
check "the wrong-host ABORT names the requested key too" 1 "web-2" "$TMP/wrong.json" "web-2"

# ── REJECT: destroys / replaces ───────────────────────────────────────────────────
# A birth is purely additive. A replace (delete+create) reads as one create to a
# naive counter while destroying a live host.
mk_plan "$TMP/replace.json" "$(printf '[%s]' "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["delete","create"]')")"
check "a REPLACE of the requested host => ABORT" 1 "destroy" "$TMP/replace.json" "web-2"

mk_plan "$TMP/destroy.json" "$(printf '[%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_volume.workspaces["web-1"]' 'hcloud_volume' '["delete"]')")"
check "any destroy anywhere in the plan => ABORT" 1 "destroy" "$TMP/destroy.json" "web-2"

# ── REJECT: a reboot-forcing in-place update on ANY host ──────────────────────────
# This arm exists because the birth `-target` set is NOT closed over the fleet.
# `hcloud_firewall_attachment.web` is a SINGLETON whose `server_ids` is
# `[for h in hcloud_server.web : h.id]`, so it must ride the birth (else the new host
# boots with no firewall — half of the #6416 failure mode). Targeting it drags every
# `hcloud_server.web` instance into the plan, web-1 included. A `placement_group_id`
# or `server_type` delta on web-1 then power-cycles the SOLE live origin behind
# app.soleur.ai, and it is layered behind the out-of-scope arm, which also catches it — this arm owns the MESSAGE, not the refusal: zero destroys, and the
# host-create count is still exactly 1.
mk_plan "$TMP/reboot.json" "$(printf '[%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_update 'hcloud_server.web["web-1"]' 'hcloud_server' \
      '{"placement_group_id":1,"server_type":"cx33"}' \
      '{"placement_group_id":2,"server_type":"cx33"}')")"
check "a reboot-forcing update on a LIVE host => ABORT" 1 "reboot" "$TMP/reboot.json" "web-2"

# The reboot arm is scoped to the two attributes that power-cycle, NOT to "any
# update" — otherwise it would be a blanket update ban wearing a specific name. A
# non-reboot delta on a live host is still rejected here, but by the ALLOW-SET, and
# the distinction is the whole point: the message an operator reads must name the
# real objection. Asserting the reboot arm stays silent is what pins its scope; a
# blanket-ban implementation passes the abort check above and fails this one.
mk_plan "$TMP/benign-update.json" "$(printf '[%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_update 'hcloud_server.web["web-1"]' 'hcloud_server' \
      '{"placement_group_id":1,"server_type":"cx33","name":"old"}' \
      '{"placement_group_id":1,"server_type":"cx33","name":"new"}')")"
check "a NON-reboot update on a live host => ABORT as out-of-scope" 1 "out-of-scope" "$TMP/benign-update.json" "web-2"
out="$(web_host_birth_gate "$TMP/benign-update.json" "web-2" 2>&1)"
cases=$((cases + 1))
if [[ "$out" != *"reboot-forcing"* ]]; then
  pass "the reboot arm stays silent on a non-reboot delta (scoped to the 2 power-cycling attributes)"
else
  fail "the reboot arm fired on a name-only change — it is a blanket update ban, not a reboot check" "n/a" "$out"
fi

# ── REJECT: any change outside the birth allow-set ────────────────────────────────
# The plan's `nested_deletes` requirement is met here rather than by re-implementing
# the five Cloudflare nested-block counters: no cloudflare_* address is in the birth
# allow-set at all, so a nested rule-array shrinkage cannot reach this path without
# first tripping this arm. Refusing the whole resource is strictly stronger than
# counting its blocks, and it does not drift when the provider schema changes.
mk_plan "$TMP/out-of-scope.json" "$(printf '[%s,%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_volume web-2 '["create"]' null)" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')" \
  "$(rc_update 'cloudflare_ruleset.seo_page_redirects' 'cloudflare_ruleset' \
      '{"rules":[{"a":1},{"b":2}]}' '{"rules":[{"a":1}]}')")"
check "a cloudflare_ruleset change riding the birth => ABORT" 1 "out-of-scope" "$TMP/out-of-scope.json" "web-2"
check "the out-of-scope ABORT names the offending address" 1 "seo_page_redirects" "$TMP/out-of-scope.json" "web-2"

# ANOTHER host's fan-out is out of scope too — one authorization births one host, and
# its sibling's volume/NIC must not ride along on the same apply.
mk_plan "$TMP/sibling-fanout.json" "$(printf '[%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_volume.workspaces["web-3"]' 'hcloud_volume' '["create"]')")"
check "a DIFFERENT host's volume riding the birth => ABORT" 1 "out-of-scope" "$TMP/sibling-fanout.json" "web-2"

# The full in-scope fan-out — all twelve addresses — must PASS. Without this control the
# allow-set could be too narrow and the gate would refuse every real birth plan, which
# is an outage dressed as a safety feature.
mk_plan "$TMP/full-fanout.json" "$(printf '[%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_volume web-2 '["create"]' null)" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')" \
  "$(rc_update 'hcloud_firewall_attachment.web' 'hcloud_firewall_attachment' '{"server_ids":[1]}' '{"server_ids":[1,2]}')" \
  "$(rc_entry 'betteruptime_heartbeat.web_zot_consumer["web-2"]' 'betteruptime_heartbeat' '["create"]')" \
  "$(rc_entry 'betteruptime_heartbeat.web_nic_guard["web-2"]' 'betteruptime_heartbeat' '["create"]')" \
  "$(rc_entry 'doppler_secret.web_zot_consumer_url["web-2"]' 'doppler_secret' '["create"]')" \
  "$(rc_entry 'doppler_secret.web_nic_guard_url["web-2"]' 'doppler_secret' '["create"]')" \
  "$(rc_entry 'betteruptime_heartbeat.web_bash_synthetic["web-2"]' 'betteruptime_heartbeat' '["create"]')" \
  "$(rc_entry 'doppler_secret.web_bash_synthetic_url["web-2"]' 'doppler_secret' '["create"]')" \
  "$(rc_update 'cloudflare_record.app' 'cloudflare_record' '{"content":"1.2.3.4"}' '{"content":"5.6.7.8"}')")"
check "the FULL twelve-address birth fan-out => PASS" 0 "PASS" "$TMP/full-fanout.json" "web-2"

# A `no-op` refresh entry is not a change and must not trip the out-of-scope arm —
# terraform emits these routinely for transitively-pulled resources.
mk_plan "$TMP/noop.json" "$(printf '[%s,%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_volume web-2 '["create"]' null)" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')" \
  "$(rc_entry 'cloudflare_record.app' 'cloudflare_record' '["no-op"]')")"
check "a no-op refresh of an out-of-scope resource => PASS" 0 "PASS" "$TMP/noop.json" "web-2"

# The apex A record is IN scope: on a web-1 birth it must update to the new address, or
# app.soleur.ai keeps resolving to the dead host. On a web-2 birth it plans as a no-op.
# Both shapes must PASS — a gate that refused the update would block the only birth that
# actually needs it.
mk_plan "$TMP/dns-update.json" "$(printf '[%s,%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_volume web-2 '["create"]' null)" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')" \
  "$(rc_update 'cloudflare_record.app' 'cloudflare_record' '{"content":"1.2.3.4"}' '{"content":"5.6.7.8"}')")"
check "the apex A record updating alongside the birth => PASS" 0 "PASS" "$TMP/dns-update.json" "web-2"

# ── GUARD 2 (#6931): the born volume is RAW, and web-1 is refused by name ─────────
#
# Two facts the arms above cannot express.
#
# (a) REQUIREMENT. The guest-side fresh-boot LUKS path (ADR-143 R3 D2) treats a device whose
#     blkid reports ext4 as a FATAL wrong plan and never reformats it. Hetzner formats at
#     create when `format` is set, so a volume born with `format = "ext4"` would reach the
#     provisioner as ext4 and the format arm would be dead code behind a green merge. The
#     host being born must therefore get a keyed hcloud_volume.workspaces[<key>] whose
#     PLANNED `after` carries no format. It reads the planned state, so it covers both a
#     create (born raw) and the documented partial-apply retry (volume already exists and
#     re-plans as a no-op): a pre-existing RAW volume passes, a pre-existing ext4 one does
#     not. `ignore_changes = [format]` on the live volume is a different fact (an existing
#     volume must not be replaced by the merge) and is pinned by its own test, not here.
#
# (b) REFUSAL. `hcloud_volume_attachment.workspaces_luks` is hard-bound to web-1's server id
#     and sits OUTSIDE this dispatch's birth fan-out (#6964). A web-1 birth through this job
#     would hand back a host with no LUKS attachment. Refusing web-1 by name is the cheapest
#     enforceable invariant and mirrors web-host-replace's by-name refusal (DC-3 narrowing).
#
# Every fixture volume below goes through rc_volume, which reproduces the provider's real
# serialisation (explicit `format: null`, API-assigned ids only in `after_unknown`).
printf '\nguard 2: raw-volume requirement and web-1 refusal\n'

# Row 1: re-add `format = "ext4"` to the web-2 volume => RED, with a named reason.
mk_plan "$TMP/g2-ext4.json" "$(printf '[%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_volume web-2 '["create"]' '"ext4"')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')")"
check "G2 row 1: a volume born with format=ext4 => ABORT" 1 "BORN-FORMATTED VOLUME" "$TMP/g2-ext4.json" "web-2"
check "G2 row 1: the ABORT names the volume address and the offending value" 1 'hcloud_volume.workspaces["web-2"]' "$TMP/g2-ext4.json" "web-2"

# Any non-null format is refused, not only ext4: the provisioner decides on blkid, so xfs is
# the same wrong plan. An EMPTY string is not null either (not provably "no format").
mk_plan "$TMP/g2-xfs.json" "$(printf '[%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_volume web-2 '["create"]' '"xfs"')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')")"
check "G2 row 1b: format=xfs is refused too (any non-null format)" 1 "BORN-FORMATTED VOLUME" "$TMP/g2-xfs.json" "web-2"
mk_plan "$TMP/g2-empty-fmt.json" "$(printf '[%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_volume web-2 '["create"]' '""')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')")"
check "G2 row 1c: format=\"\" is refused (not provably unset)" 1 "BORN-FORMATTED VOLUME" "$TMP/g2-empty-fmt.json" "web-2"

# A format that is UNKNOWN at plan time (after_unknown.format=true) cannot be proven absent.
mk_plan "$TMP/g2-unknown-fmt.json" "$(printf '[%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_volume web-2 '["create"]' ABSENT | jq -c '.change.after_unknown.format = true')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')")"
check "G2 row 1d: a format unknown at plan time => ABORT (cannot prove raw)" 1 "BORN-FORMATTED VOLUME" "$TMP/g2-unknown-fmt.json" "web-2"

# The volume entry MISSING from the plan: the -target set dropped it, so nothing proves it raw.
mk_plan "$TMP/g2-no-volume.json" "$(printf '[%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')")"
check "G2 row 1e: no keyed volume entry in the plan => ABORT" 1 "hcloud_volume.workspaces" "$TMP/g2-no-volume.json" "web-2"

# Partial-apply retry (the documented recovery path): the volume already exists and
# re-plans as a no-op. A raw one passes; an ext4 one is the live-volume shape and is refused.
mk_plan "$TMP/g2-retry-raw.json" "$(printf '[%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_volume web-2 '["no-op"]' null)" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')")"
check "G2 retry: a pre-existing RAW volume (no-op) alongside the birth => PASS" 0 "PASS" "$TMP/g2-retry-raw.json" "web-2"
mk_plan "$TMP/g2-retry-ext4.json" "$(printf '[%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_volume web-2 '["no-op"]' '"ext4"')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')")"
check "G2 retry: a pre-existing ext4 volume (no-op) would reach the provisioner => ABORT" 1 "BORN-FORMATTED VOLUME" "$TMP/g2-retry-ext4.json" "web-2"

# Row 2: remove the volume attachment from the birth plan => RED. (Pre-existing arm, now
# pinned with a COMPLIANT raw volume present, so the refusal can only be the attachment.)
mk_plan "$TMP/g2-no-attach.json" "$(printf '[%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_volume web-2 '["create"]' null)")"
check "G2 row 2: raw volume present but NO volume attachment => ABORT" 1 "hcloud_volume_attachment" "$TMP/g2-no-attach.json" "web-2"

# Row 3: request web-1 while EVERY other arm is satisfied => RED with a named refusal. The
# fixture is a perfectly compliant web-1 birth, so the only thing left to object is the name.
mk_plan "$TMP/g2-web1.json" "$(printf '[%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-1"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-1"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_volume web-1 '["create"]' null)" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-1"]' 'hcloud_volume_attachment' '["create"]')")"
check "G2 row 3: a fully-compliant web-1 birth request => ABORT (named refusal)" 1 "REFUSES web-1 by name" "$TMP/g2-web1.json" "web-1"
check "G2 row 3: the refusal names the LUKS attachment it cannot cover" 1 "workspaces_luks" "$TMP/g2-web1.json" "web-1"
# The refusal must not depend on the plan's contents: an unrelated plan still hits the name.
check "G2 row 3b: the web-1 refusal holds against the happy web-2 plan too" 1 "REFUSES web-1 by name" "$TMP/happy.json" "web-1"

# Row 4: a SECOND created host after a compliant first => RED (cardinality), with the first
# host fully compliant including its raw volume so the second is the only objection.
mk_plan "$TMP/g2-two-hosts.json" "$(printf '[%s,%s,%s,%s,%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_volume web-2 '["create"]' null)" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')" \
  "$(rc_entry 'hcloud_server.web["web-3"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-3"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_volume web-3 '["create"]' null)" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-3"]' 'hcloud_volume_attachment' '["create"]')")"
check "G2 row 4: a second created host after a compliant first => ABORT" 1 "exactly 1" "$TMP/g2-two-hosts.json" "web-2"

# Row 5: zero resource_changes => RED, not a vacuous pass. Both the empty array and a
# document with the key missing entirely: a gate that scores zero-of-everything must refuse.
mk_plan "$TMP/g2-empty.json" '[]'
check "G2 row 5: an EMPTY resource_changes array => ABORT (not a vacuous pass)" 1 "ABORT" "$TMP/g2-empty.json" "web-2"
printf '{"format_version":"1.2"}\n' > "$TMP/g2-nokey.json"
check "G2 row 5b: a plan with no resource_changes key => ABORT" 1 "ABORT" "$TMP/g2-nokey.json" "web-2"

# Row 8: a volume entry with NO `after_unknown` (or a null one) is a document the gate cannot classify. It used
# to be read as `{}` ("nothing unknown"), the one fail-OPEN input; a real `terraform show -json` plan always
# carries it, so the absence ABORTS.
mk_plan "$TMP/g2-no-after-unknown.json" "$(printf '[%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_volume web-2 '["create"]' null | jq -c 'del(.change.after_unknown)')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')")"
check "G2 row 8: a raw volume entry with NO after_unknown key => ABORT (fail-closed)" 1 "after-unknown-absent" "$TMP/g2-no-after-unknown.json" "web-2"
mk_plan "$TMP/g2-null-after-unknown.json" "$(printf '[%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_volume web-2 '["create"]' null | jq -c '.change.after_unknown = null')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')")"
check "G2 row 8b: a raw volume entry with a null after_unknown => ABORT (fail-closed)" 1 "after-unknown-absent" "$TMP/g2-null-after-unknown.json" "web-2"

# Row 7: MUST-PASS. A web-2 birth whose volume carries extra NON-format attributes
# (a different size, delete_protection on, automount off, extra labels — including a label
# literally named "format", which a text-grep implementation of the arm would trip on).
# Without this control the arm could be "any non-trivial volume attribute is refused", which
# is an outage dressed as a safety feature.
mk_plan "$TMP/g2-extra-attrs.json" "$(printf '[%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_volume web-2 '["create"]' null '{"size":200,"delete_protection":true,"automount":false,"labels":{"app":"soleur-web-platform","format":"ext4","tier":"fresh-boot-luks"}}')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')")"
check "G2 row 7: MUST-PASS web-2 birth, raw volume with extra non-format attributes => PASS" 0 "PASS" "$TMP/g2-extra-attrs.json" "web-2"
# And with the `format` key OMITTED from `after` altogether (the other "no format" shape).
mk_plan "$TMP/g2-absent-fmt.json" "$(printf '[%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_volume web-2 '["create"]' ABSENT)" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')")"
check "G2 row 7b: MUST-PASS web-2 birth, volume with the format key omitted => PASS" 0 "PASS" "$TMP/g2-absent-fmt.json" "web-2"

# ── REJECT: unparseable input (fail-closed) ───────────────────────────────────────
# "I could not check" must never read as "it is fine". This gate authorizes a
# billing host on a production network; an unreadable plan is an abort, not a pass.
printf 'not json at all\n' > "$TMP/garbage.json"
check "unparseable plan JSON => fail-closed ABORT" 1 "failed" "$TMP/garbage.json" "web-2"

check "missing plan file => fail-closed ABORT" 1 "not found" "$TMP/nonexistent.json" "web-2"

mk_plan "$TMP/nochanges.json" 'null'
check "null resource_changes => fail-closed ABORT" 1 "" "$TMP/nochanges.json" "web-2"

# An entry with NO `.change.actions` at all. jq's `null | index("delete")` returns null
# rather than erroring, so such an entry is silently DROPPED by the destroy/out-of-scope
# selects — a resource that vanishes from the work-list instead of failing closed.
#
# This aborts today only by ACCIDENT: `.change.actions | any(...)` happens to error on
# null, so the out_of_scope counter comes back empty and trips the numeric check. That is
# one jq expression away from silently passing, and the failure it would then hide is a
# destroy the gate could not see. Assert the shape explicitly, and assert the MESSAGE
# names it — a generic "counter parse failed" tells the operator nothing about which
# entry is unclassifiable. Mirrors stock-preflight-gate.sh's identical guard.
mk_plan "$TMP/noactions.json" "$(printf '[%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_noactions 'hcloud_volume.workspaces["web-2"]' 'hcloud_volume')")"
check "an entry with no .change.actions => fail-closed ABORT" 1 "unclassifiable" "$TMP/noactions.json" "web-2"
check "the unclassifiable ABORT names the offending address" 1 'hcloud_volume.workspaces["web-2"]' "$TMP/noactions.json" "web-2"

# ── REJECT: no host key supplied ──────────────────────────────────────────────────
out="$(web_host_birth_gate "$TMP/happy.json" "" 2>&1)"; rc=$?
cases=$((cases + 1))
if [[ "$rc" -eq 1 && "$out" == *"host key"* ]]; then
  pass "empty host key => ABORT (cannot verify identity without the request)"
else
  fail "empty host key must abort" "$rc" "$out"
fi

# ── MUTATION SECTION ──────────────────────────────────────────────────────────────
# Every reject arm above is only worth what its mutation proves.
#
# THE ARMS ARE NOT INDEPENDENT, and pretending otherwise is how a mutation battery
# lies. The out-of-scope allow-set is keyed on the requested host, so it already
# refuses a create of the WRONG host, a SECOND host, and any update to a live one —
# it strictly subsumes the identity, cardinality and reboot arms. The naive contract
# "neuter arm X and the bad plan sails through" is therefore FALSE for those three by
# construction: a second arm catches the plan, rc stays 1, and a battery written that
# way reports them dead when they are merely layered.
#
# So there are two contracts here, and each arm is filed under the one that is true
# of it:
#
#   SOLE-GUARD  neuter it and the plan is ACCEPTED (rc 0). Only provable for an arm
#               that is genuinely the last line for its fixture.
#   LAYERED     neuter it and the plan is still REJECTED (rc 1), but its own
#               signature disappears from the output and a DIFFERENT arm's appears.
#               That proves two things at once: this arm is what actually caught the
#               plan, and removing it does not open the door.
#
# Both contracts fail loudly if the arm is absent, because both first require the
# mutation to change the file at all (the non-vacuity floor in mutate_and_check).
printf '\nmutation checks (each neuters one guard; the arm it protects must flip)\n'

mutate_and_check() {
  local label="$1" sed_expr="$2" plan="$3" key="$4"
  local mutated out rc
  cases=$((cases + 1))
  mutated="$TMP/mutated-gate.sh"
  sed "$sed_expr" "$GATE" > "$mutated"
  # NON-VACUITY FLOOR — the reason this helper is trustworthy at all.
  #
  # `sed` exits 0 when its expression matches NOTHING, so a mutation aimed at a guard
  # that does not exist emits a byte-identical copy of the gate. The bad plan then
  # sails through the un-neutered gate, rc is 0, and this helper reports the arm as
  # "load-bearing" — the strongest possible green for the weakest possible reason.
  # That is not hypothetical: every mutation below returned that exact false green
  # while the two arms they name were still unimplemented. Requiring the file to
  # actually differ is what separates "I removed the guard and the plan got through"
  # from "there was never a guard to remove".
  if cmp -s "$mutated" "$GATE"; then
    fail "$label — the mutation matched NOTHING in the gate (byte-identical copy). Either the guard is missing or the sed expression drifted from the source; this check would have reported a vacuous pass." "n/a" "no textual change"
    return
  fi
  # shellcheck source=/dev/null
  out="$(bash -c "source '$PREAMBLE'; source '$mutated'; web_host_birth_gate '$plan' '$key'" 2>&1)"; rc=$?
  if [[ "$rc" -eq 0 ]]; then
    pass "$label (arm is load-bearing — neutering it lets the bad plan through)"
  else
    fail "$label — the arm did NOT change behavior when neutered; it may be dead code" "$rc" "$out"
  fi
}

# mutate_layered <label> <sed-expr> <plan> <key> <own-signature> <fallback-signature>
#
# The LAYERED contract. Asserts, after neutering: the file changed (non-vacuity), the
# plan is still rejected, this arm's signature is GONE, and the fallback arm's is
# present. Dropping any one of those four turns this into a check that cannot fail.
mutate_layered() {
  local label="$1" sed_expr="$2" plan="$3" key="$4" own="$5" fallback="$6"
  local mutated base out rc
  cases=$((cases + 1))
  mutated="$TMP/mutated-layered.sh"
  sed "$sed_expr" "$GATE" > "$mutated"
  if cmp -s "$mutated" "$GATE"; then
    fail "$label — the mutation matched NOTHING in the gate (byte-identical copy); the guard is missing or the sed expression drifted." "n/a" "no textual change"
    return
  fi
  # Control: the UNMUTATED gate must reject this plan via THIS arm. Without it, an
  # arm that never fired for this fixture would still satisfy "signature absent".
  base="$(web_host_birth_gate "$plan" "$key" 2>&1)"
  if [[ "$base" != *"$own"* ]]; then
    fail "$label — the unmutated gate did not reject this plan via the '$own' arm; the fixture does not exercise it." "n/a" "$base"
    return
  fi
  out="$(bash -c "source '$PREAMBLE'; source '$mutated'; web_host_birth_gate '$plan' '$key'" 2>&1)"; rc=$?
  if [[ "$rc" -eq 1 && "$out" != *"$own"* && "$out" == *"$fallback"* ]]; then
    pass "$label (layered — owns the rejection; neutering it hands off to '$fallback', never to PASS)"
  else
    fail "$label — layered contract broken (want rc=1, '$own' absent, '$fallback' present)" "$rc" "$out"
  fi
}

# SOLE-GUARD: an IN-SCOPE destroy. Every address here is in web-2's fan-out, so the
# out-of-scope arm counts zero and the destroy arm is genuinely the last line.
# Neutering it therefore ACCEPTS a plan that deletes web-2's own data volume.
mk_plan "$TMP/inscope-destroy.json" "$(printf '[%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')" \
  "$(rc_entry 'hcloud_volume.workspaces["web-2"]' 'hcloud_volume' '["delete"]')")"
check "an IN-SCOPE destroy (the host's own volume) => ABORT" 1 "destroy" "$TMP/inscope-destroy.json" "web-2"
mutate_and_check "destroy guard" 's/if \[\[ "\$destroys" -ne 0 \]\]; then/if false; then/' "$TMP/inscope-destroy.json" "web-2"

# SOLE-GUARD: the cloudflare ruleset is out of scope and nothing else objects to it.
mutate_and_check "out-of-scope guard" 's/if \[\[ "\$out_of_scope" -ne 0 \]\]; then/if false; then/' "$TMP/out-of-scope.json" "web-2"

# SOLE-GUARD: the actions-shape check.
#
# Worth recording how this arm was classified, because the first reading was wrong. Before
# the guard existed, a no-actions plan DID abort — so it looked layered, with the numeric
# counter-validation as the backstop. Measuring the mutation says otherwise: neuter this
# arm and the plan PASSES. The pre-guard abort came from the `offenders` extraction and
# the ordering around it, not from a second arm that would still catch it.
#
# That is the whole reason the mutation is measured rather than reasoned about. "Something
# else would catch it" is the most comfortable thing to believe about a guard you are
# about to weaken, and here it was false.
#
# Anchored on the ABORT line's own literal rather than the multi-line `jq -e` condition:
# that condition spans two lines and is dense with regex metacharacters, so a sed aimed at
# it is brittle in a way the non-vacuity floor would (correctly) report as a missing guard.
# SOLE-GUARD: the requirement arm. No prohibition arm can catch a MISSING member — that
# is the whole point of adding it — so neutering it must let the #6416 plan through, and
# does. This is the one mutation in the battery whose fixture is a plan that is dangerous
# by OMISSION rather than by commission.
mutate_and_check "required-creates guard" 's/if \[\[ "\$required_creates" -ne 1 \]\]; then/if false; then/' \
  "$TMP/no-nic.json" "web-2"

# THE CLASSIFIABILITY ARM MOVED TO THE SHARED PREAMBLE (#6997), so this is no longer a
# SOLE-GUARD mutation of this gate's own source — the guard is not in this file any more.
# It is now proved from the preamble's side, in test-plan-gate-preamble.sh, which owns both
# the assertion and its four non-vacuity probes.
#
# What is asserted HERE is the property that file cannot see: that this gate INVOKES the
# preamble rather than merely sourcing it. Neutering the call must leave the plan rejected
# (the numeric assert below still catches a no-actions plan) while the PREAMBLE-DISTINCTIVE
# signature disappears.
#
# THE ANCHOR IS NOT THE GATE NAME. Every abort this gate emits — including its own — is
# prefixed "web_host_birth_gate:", so a gate-name anchor cannot tell a preamble abort from a
# gate abort, and an arm built on it would be a redness detector rather than a binding.
mutate_layered "classifiability call (invoked, not merely sourced)" \
  's/^  plan_gate_assert_classifiable .*/  :/' \
  "$TMP/noactions.json" "web-2" \
  "unclassifiable plan entry" "counter parse failed"

# LAYERED: a create of web-1 is both an identity mismatch and out of scope. The
# identity arm runs first and owns the message; the allow-set is the backstop.
mutate_layered "identity guard" 's/if \[\[ "\$created_addr" != "\$want_addr" \]\]; then/if false; then/' \
  "$TMP/wrong.json" "web-2" "IDENTITY MISMATCH" "out-of-scope"

# LAYERED: a second host create is both a cardinality breach and out of scope.
mutate_layered "cardinality guard" 's/if \[\[ "\$creates" -ne 1 \]\]; then/if false; then/' \
  "$TMP/two.json" "web-2" "expected exactly 1" "out-of-scope"

# LAYERED: a web-1 power-cycle is both a reboot and an out-of-scope change today.
# The reboot arm earns its place by naming the consequence — and by surviving a
# future widening of the allow-set, which would silence the backstop but not it.
mutate_layered "reboot guard" 's/if \[\[ "\$reboot_updates" -ne 0 \]\]; then/if false; then/' \
  "$TMP/reboot.json" "web-2" "reboot-forcing" "out-of-scope"



# GUARD 2 MUTATIONS (#6931). Both arms are SOLE guards for their fixtures: the web-1 plan
# satisfies every other arm, and the ext4 volume plan is otherwise a perfect birth, so
# neutering the arm lets the bad plan through.
mutate_and_check "G2 raw-volume guard" 's/if \[\[ "\$vol_verdict" != "raw" \]\]; then/if false; then/' \
  "$TMP/g2-ext4.json" "web-2"
mutate_and_check "G2 web-1 refusal" 's/if \[\[ "\$host_key" == "\$_WEB_HOST_BIRTH_LUKS_PINNED_KEY" \]\]; then/if false; then/' \
  "$TMP/g2-web1.json" "web-1"
# The unknown-format branch: a computed `format` cannot be proven absent. Neuter that branch
# alone (the value branch still sees `format` absent from `after`) and the plan sails through.
mutate_and_check "G2 format-unknown branch" 's/elif (\$c.after_unknown | if type/elif false and (\$c.after_unknown | if type/' \
  "$TMP/g2-unknown-fmt.json" "web-2"
# The absent-after_unknown branch is LAYERED (the generic non-object branch behind it also aborts, as
# `format-unknown`): neutering it must hand off to that arm, never to PASS. The sole fail-open input
# was `// {}`, which no longer exists, so the row below pins that the plan can never reach `raw`.
mutate_layered "G2 after-unknown-absent branch" 's/elif \$c.after_unknown == null then/elif false then/' \
  "$TMP/g2-no-after-unknown.json" "web-2" "raw (after-unknown-absent)" "raw (format-unknown)"
# The value branch: key present with a non-null value. Neutered, the ext4 plan reads raw.
mutate_and_check "G2 format-value branch" 's/elif (\$c.after | has("format")) and/elif false and (\$c.after | has("format")) and/' \
  "$TMP/g2-ext4.json" "web-2"

# ── OPT-IN WEB-1 ABSENT-CREATE RECOVERY GATE (Ref #14081) ─────────────────────────
# Generic web_host_birth_gate above stays 100% untouched and continues refusing web-1 outright.
# All fixtures below are synthesized (200000001+ / 300000001+ / 400000001+, 10.0.1.12, single-quoted key).
printf '\n=== opt-in web1 absent-create recovery gate ===\n\n'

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

W1_REC_KEY='web-1'
W2_REC_KEY='web-2'
REC_VOL_ID='300000001'
REC_OTHER_VOL_ID='300000002'
REC_PG_ID='400000001'
REC_OTHER_PG_ID='400000002'
REC_W2_SID='200000002'
REC_PRIV_IP='10.0.1.12'

IFS=$'\t' read -r REC_TS_OLD REC_TS_EPOCH REC_TS_COL REC_TS_EXPIRED REC_TS_FUTURE REC_TS_VALID REC_TS_TTL25H < <(python3 -I - <<'PY'
import datetime
now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
fmt = lambda dt: dt.strftime("%Y-%m-%dT%H:%M:%SZ")
print("\t".join([
    fmt(now - datetime.timedelta(hours=2)),
    fmt(now - datetime.timedelta(minutes=2)),
    fmt(now - datetime.timedelta(minutes=1)),
    fmt(now - datetime.timedelta(seconds=30)),
    fmt(now + datetime.timedelta(minutes=10)),
    fmt(now + datetime.timedelta(hours=1)),
    fmt(now + datetime.timedelta(hours=25)),
]))
PY
)

mk_rec_evidence() {
  local f="$1" overrides="${2:-}"
  [[ -n "$overrides" ]] || overrides='{}'
  assert_fixture_dir "$f"
  jq -cn \
    --arg vol "$REC_VOL_ID" \
    --arg pg "$REC_PG_ID" \
    --arg w2sid "$REC_W2_SID" \
    --arg ip "$REC_PRIV_IP" \
    --arg t_ep "$REC_TS_EPOCH" \
    --arg t_col "$REC_TS_COL" \
    --arg t_val "$REC_TS_VALID" \
    --argjson ov "$overrides" '
    {
      inventory_source: "live_server_and_volume_inventory",
      inventory_complete: true,
      epoch_correlated: true,
      apply_epoch: $t_ep,
      collected_at: $t_col,
      valid_until: $t_val,
      web1_absent_live: true,
      live_web1_server_count: 0,
      volume_id: ($vol | tonumber),
      placement_group_id: ($pg | tonumber),
      expected_web2_server_id: ($w2sid | tonumber),
      expected_private_ip: $ip,
      volume_unassigned: true,
      attached_server_id: null,
      volume_delete_protection: true,
      mounts_active: 0,
      active_writers: 0,
      image_tag: "sha-0123456789abcdef",
      luks_profile: "primary",
      coherent_recovery_pair: true,
      qf_equivalent_proven: true,
      run_attempt: 1,
      prior_run_id: "9000000001",
      run_id: "9000000002"
    } + $ov' > "$f"
}

mk_rec_plan() {
  local f="$1" jq_patch="${2:-.}"
  assert_fixture_dir "$f"
  jq -cn --arg w1 "$W1_REC_KEY" --arg vol "$REC_VOL_ID" --arg pg "$REC_PG_ID" --arg w2sid "$REC_W2_SID" --arg ip "$REC_PRIV_IP" '
    {
      format_version: "1.2",
      resource_changes: [
        {
          address: ("hcloud_server.web[\"" + $w1 + "\"]"),
          type: "hcloud_server",
          change: {
            actions: ["create"],
            before: null,
            after: {
              placement_group_id: ($pg | tonumber),
              keep_disk: true,
              shutdown_before_deletion: false
            },
            after_unknown: { id: true, ipv4_address: true }
          }
        },
        {
          address: ("hcloud_server_network.web[\"" + $w1 + "\"]"),
          type: "hcloud_server_network",
          change: {
            actions: ["create"],
            before: null,
            after: { ip: $ip, network_id: 1 },
            after_unknown: { id: true, server_id: true }
          }
        },
        {
          address: "hcloud_volume_attachment.workspaces_luks",
          type: "hcloud_volume_attachment",
          change: {
            actions: ["create"],
            before: null,
            after: { volume_id: ($vol | tonumber), automount: false },
            after_unknown: { id: true, server_id: true }
          }
        },
        {
          address: "hcloud_firewall_attachment.web",
          type: "hcloud_firewall_attachment",
          change: {
            actions: ["update"],
            before: { server_ids: [($w2sid | tonumber)] },
            after: { server_ids: [null, ($w2sid | tonumber)] },
            after_unknown: { server_ids: [true, false] }
          }
        }
      ],
      configuration: {
        root_module: {
          resources: [
            {
              address: "hcloud_server.web",
              lifecycle: { create_before_destroy: false, ignore_changes: [] }
            },
            {
              address: "hcloud_volume_attachment.workspaces_luks",
              lifecycle: { prevent_destroy: true },
              expressions: {
                server_id: {
                  references: [("hcloud_server.web[\"" + $w1 + "\"].id"), ("hcloud_server.web[\"" + $w1 + "\"]")]
                }
              }
            }
          ]
        }
      }
    }' | jq -c "$jq_patch" > "$f"
}

check_rec() {
  local name="$1" want_rc="$2" needle="$3" plan="$4" ev="$5" vol="${6:-$REC_VOL_ID}" pg="${7:-$REC_PG_ID}"
  local out rc
  cases=$((cases + 1))
  out="$(web1_birth_gate_recovery_absent_create "$plan" "$ev" "$vol" "$pg" 2>&1)"; rc=$?
  if [[ "$rc" -eq "$want_rc" && "$out" == *"$needle"* ]]; then
    pass "$name"
  else
    fail "$name (want rc=$want_rc containing '$needle')" "$rc" "$out"
  fi
}

check_rec_sete() {
  local name="$1" want_rc="$2" needle="$3" plan="$4" ev="$5"
  local out rc
  cases=$((cases + 1))
  out="$(bash -c "set -euo pipefail; source $(printf '%q' "$PREAMBLE"); source $(printf '%q' "$GATE"); web1_birth_gate_recovery_absent_create $(printf '%q' "$plan") $(printf '%q' "$ev") $(printf '%q' "$REC_VOL_ID") $(printf '%q' "$REC_PG_ID")" 2>&1)"; rc=$?
  if [[ "$rc" -eq "$want_rc" && "$out" == *"$needle"* ]]; then
    pass "$name"
  else
    fail "$name (want rc=$want_rc containing '$needle')" "$rc" "$out"
  fi
}

mutate_rec_sole() {
  local label="$1" sed_expr="$2" plan="$3" ev="$4"
  local mutated base out rc
  cases=$((cases + 1))
  mutated="$TMP/mutated-rec-birth-gate.sh"
  assert_fixture_dir "$mutated"
  sed "$sed_expr" "$GATE" > "$mutated"
  if cmp -s "$mutated" "$GATE"; then
    fail "$label — mutation matched NOTHING in gate (byte-identical copy)" "n/a" "no textual change"
    return
  fi
  base="$(web1_birth_gate_recovery_absent_create "$plan" "$ev" "$REC_VOL_ID" "$REC_PG_ID" 2>&1)"; rc=$?
  if [[ "$rc" -eq 0 ]]; then
    fail "$label — unmutated gate already passed; fixture is not a reject case" "$rc" "$base"
    return
  fi
  out="$(bash -c "source $(printf '%q' "$PREAMBLE"); source $(printf '%q' "$mutated"); web1_birth_gate_recovery_absent_create $(printf '%q' "$plan") $(printf '%q' "$ev") $(printf '%q' "$REC_VOL_ID") $(printf '%q' "$REC_PG_ID")" 2>&1)"; rc=$?
  if [[ "$rc" -eq 0 ]]; then
    pass "$label (opt-in sole guard — neutering it accepts the unsafe recovery input)"
  else
    fail "$label — neutering guard still rejected" "$rc" "$out"
  fi
}

mk_rec_evidence "$TMP/rec-ev-ok.json"
mk_rec_plan "$TMP/rec-plan-ok.json"
_st_instrument check_rec \
  'check_rec "self-test" 1 "PASS" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-ok.json"' \
  'check_rec "self-test" 0 "PASS" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-ok.json"'

check_rec "REC: happy absent-create recovery plan + complete fresh live evidence => PASS" \
  0 "PASS" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-ok.json"

# Xtrace refusal => rc 78.
cases=$((cases + 1))
out="$(bash -c "source $(printf '%q' "$PREAMBLE"); source $(printf '%q' "$GATE"); set -x; web1_birth_gate_recovery_absent_create $(printf '%q' "$TMP/rec-plan-ok.json") $(printf '%q' "$TMP/rec-ev-ok.json") $(printf '%q' "$REC_VOL_ID") $(printf '%q' "$REC_PG_ID")" 2>&1)"; rc=$?
if [[ "$rc" -eq 78 && "$out" == *"xtrace"* ]]; then
  pass "REC: xtrace enabled => ABORT rc 78"
else
  fail "REC: xtrace enabled => ABORT rc 78" "$rc" "$out"
fi

# Must-PASS Terraform 1.10 nested empty after_unknown skeletons + no-op deps.
mk_rec_plan "$TMP/rec-plan-tf110.json" '
  .resource_changes[0].change.after_unknown = { id: true, labels: {}, public_net: [{}], placement_group_id: {}, keep_disk: {}, shutdown_before_deletion: {} }
  | .resource_changes[1].change.after_unknown = { id: true, server_id: true, ip: {} }
  | .resource_changes[2].change.after_unknown = { id: true, server_id: true, automount: {}, volume_id: {} }
  | .resource_changes += [
      {address: "hcloud_volume.workspaces_luks", type: "hcloud_volume", change: {actions: ["no-op"], before: {}, after: {}}},
      {address: "hcloud_placement_group.web_spread", type: "hcloud_placement_group", change: {actions: ["no-op"], before: {}, after: {}}},
      {address: "hcloud_server.web[\"web-2\"]", type: "hcloud_server", change: {actions: ["no-op"], before: {}, after: {}}}
    ]'
check_rec "REC: MUST-PASS Terraform 1.10 empty nested after_unknown skeleton + no-ops => PASS" \
  0 "PASS" "$TMP/rec-plan-tf110.json" "$TMP/rec-ev-ok.json"

# Generic web_host_birth_gate MUST still refuse web-1 outright on the exact same recovery plan.
check "REC: generic web_host_birth_gate still refuses web-1 on the recovery plan" \
  1 "REFUSES" "$TMP/rec-plan-ok.json" "$W1_REC_KEY"

# Evidence rejections: weak inventory sources, freshness, strict numeric prior_run_id, strict JSON, set -e.
for _bad_src in configuration_only hostname_only stock_only pinned_id_list_only; do
  mk_rec_evidence "$TMP/rec-ev-${_bad_src}.json" "{\"inventory_source\":\"${_bad_src}\"}"
  check_rec "REC: ${_bad_src} inventory source refused => ABORT" \
    1 "inventory_source" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-${_bad_src}.json"
done

mk_rec_evidence "$TMP/rec-ev-incomplete.json" '{"inventory_complete":false}'
check_rec "REC: incomplete inventory refused => ABORT" \
  1 "inventory_complete" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-incomplete.json"

mk_rec_evidence "$TMP/rec-ev-no-epoch.json" '{"epoch_correlated":false}'
check_rec "REC: uncorrelated apply epoch refused => ABORT" \
  1 "epoch_correlated" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-no-epoch.json"

mk_rec_evidence "$TMP/rec-ev-bad-cal.json" '{"collected_at":"9999-99-99T99:99:99Z"}'
check_rec "REC: impossible calendar date in collected_at refused (CQA-08) => ABORT" \
  1 "collected_at" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-bad-cal.json"

mk_rec_evidence "$TMP/rec-ev-expired.json" "{\"collected_at\":\"${REC_TS_OLD}\",\"valid_until\":\"${REC_TS_EXPIRED}\"}"
check_rec "REC: expired recovery evidence refused (DIG-02) => ABORT" \
  1 "evidence_expired" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-expired.json"

mk_rec_evidence "$TMP/rec-ev-future.json" "{\"collected_at\":\"${REC_TS_FUTURE}\"}"
check_rec "REC: future collected_at (> +5m) refused => ABORT" \
  1 "collected_at_future" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-future.json"

mk_rec_evidence "$TMP/rec-ev-ttl25h.json" "{\"valid_until\":\"${REC_TS_TTL25H}\"}"
check_rec "REC: recovery evidence TTL > 24h refused => ABORT" \
  1 "ttl_exceeds_24h" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-ttl25h.json"

mk_rec_evidence "$TMP/rec-ev-not-absent.json" '{"web1_absent_live":false,"live_web1_server_count":1}'
check_rec "REC: web-1 still present live refused => ABORT" \
  1 "web1_absent_live" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-not-absent.json"

mk_rec_evidence "$TMP/rec-ev-assigned.json" '{"volume_unassigned":false,"attached_server_id":200000001}'
check_rec "REC: volume not unassigned refused => ABORT" \
  1 "volume_unassigned" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-assigned.json"

mk_rec_evidence "$TMP/rec-ev-unprot.json" '{"volume_delete_protection":false}'
check_rec "REC: volume_delete_protection=false refused => ABORT" \
  1 "volume_delete_protection" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-unprot.json"

mk_rec_evidence "$TMP/rec-ev-mounts.json" '{"mounts_active":1}'
check_rec "REC: mounts_active=1 refused => ABORT" \
  1 "mounts_active" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-mounts.json"

mk_rec_evidence "$TMP/rec-ev-writers.json" '{"active_writers":1}'
check_rec "REC: active_writers=1 refused => ABORT" \
  1 "active_writers" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-writers.json"

mk_rec_evidence "$TMP/rec-ev-latest.json" '{"image_tag":"latest"}'
check_rec "REC: image_tag=latest refused => ABORT" \
  1 "image_tag" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-latest.json"

mk_rec_evidence "$TMP/rec-ev-standby.json" '{"luks_profile":"standby"}'
check_rec "REC: luks_profile!=primary refused => ABORT" \
  1 "luks_profile" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-standby.json"

mk_rec_evidence "$TMP/rec-ev-incoherent.json" '{"coherent_recovery_pair":false}'
check_rec "REC: coherent_recovery_pair=false refused => ABORT" \
  1 "coherent_recovery_pair" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-incoherent.json"

mk_rec_evidence "$TMP/rec-ev-no-qf.json" '{"qf_equivalent_proven":false}'
check_rec "REC: qf_equivalent_proven=false refused => ABORT" \
  1 "qf_equivalent_proven" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-no-qf.json"

mk_rec_evidence "$TMP/rec-ev-attempt2.json" '{"run_attempt":2}'
check_rec "REC: run_attempt!=1 refused => ABORT" \
  1 "run_attempt" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-attempt2.json"

mk_rec_evidence "$TMP/rec-ev-no-prior.json" '{"prior_run_id":""}'
check_rec "REC: empty prior_run_id refused => ABORT" \
  1 "prior_run_id" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-no-prior.json"

mk_rec_evidence "$TMP/rec-ev-nonnum-prior.json" '{"prior_run_id":"run-abc"}'
check_rec "REC: non-numeric prior_run_id refused => ABORT" \
  1 "prior_run_id" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-nonnum-prior.json"

mk_rec_evidence "$TMP/rec-ev-self-runid-num.json" '{"prior_run_id":"9000000001","run_id":9000000001}'
check_rec "REC: numeric run_id matching string prior_run_id refused (CQA-08) => ABORT" \
  1 "prior_run_id" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-self-runid-num.json"

mk_rec_evidence "$TMP/rec-ev-pub-ip.json" '{"expected_private_ip":"192.0.2.10"}'
check_rec "REC: non-RFC1918 expected_private_ip refused => ABORT" \
  1 "expected_private_ip" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-pub-ip.json"

printf '{"inventory_source":"configuration_only","inventory_source":"live_server_and_volume_inventory"}\n' > "$TMP/rec-ev-dup.json"
check_rec "REC: duplicate keys in evidence JSON refused (SEC-04) => ABORT" \
  1 "duplicate_key" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-dup.json"

check_rec_sete "REC: malformed evidence JSON under set -euo pipefail emits clean ABORT rc=1 (CQA-01)" \
  1 "ABORT" "$TMP/rec-plan-ok.json" "$TMP/garbage.json"

# Plan rejections: preamble, strict JSON, markers, Phase-R parity guards (SEC-01/SEC-03/DIG-02/UI-02/PAT-1/PAT-4).
check_rec "REC: unreadable plan refused via preamble => ABORT" \
  1 "unparseable" "$TMP/garbage.json" "$TMP/rec-ev-ok.json"

check_rec "REC: unclassifiable plan refused via preamble => ABORT" \
  1 "unclassifiable" "$TMP/noactions.json" "$TMP/rec-ev-ok.json"

cat "$TMP/rec-plan-ok.json" "$TMP/rec-plan-ok.json" > "$TMP/rec-plan-multidoc.json"
check_rec "REC: multi-document JSON stream refused (SEC-04/PAT-4) => ABORT" \
  1 "multi_doc" "$TMP/rec-plan-multidoc.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-deposed.json" '.resource_changes[0].deposed = "deadbeef"'
check_rec "REC: deposed plan marker refused => ABORT" \
  1 "deposed" "$TMP/rec-plan-deposed.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-importing.json" '.resource_changes[1].change.importing = {"id":"1"}'
check_rec "REC: importing plan marker refused => ABORT" \
  1 "importing" "$TMP/rec-plan-importing.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-after-unk-true.json" '.resource_changes[0].change.after_unknown = true'
check_rec "REC: non-object truthy after_unknown=true fails closed (SEC-01/PAT-1) => ABORT" \
  1 "placement_group_id" "$TMP/rec-plan-after-unk-true.json" "$TMP/rec-ev-ok.json"

mk_rec_evidence "$TMP/rec-ev-float-runid.json" '{"run_id":12345.0}'
check_rec "REC: float run_id=12345.0 refused (FV-4) => ABORT" \
  1 "prior_run_id" "$TMP/rec-plan-ok.json" "$TMP/rec-ev-float-runid.json"

mk_rec_plan "$TMP/rec-plan-replace.json" '.resource_changes[0].change.actions = ["delete","create"]'
check_rec "REC: delete+create on server refused (must be create-only) => ABORT" \
  1 "destroy/forget" "$TMP/rec-plan-replace.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-forget.json" '.resource_changes += [{address:"hcloud_volume.workspaces_luks",type:"hcloud_volume",change:{actions:["forget"],before:{},after:null}}]'
check_rec "REC: forget anywhere in plan refused => ABORT" \
  1 "destroy/forget" "$TMP/rec-plan-forget.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-wrong-pg.json" ".resource_changes[0].change.after.placement_group_id = ${REC_OTHER_PG_ID}"
check_rec "REC: wrong create-time placement_group_id refused => ABORT" \
  1 "placement_group_id" "$TMP/rec-plan-wrong-pg.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-keepdisk.json" '.resource_changes[0].change.after.keep_disk = false'
check_rec "REC: keep_disk=false refused (SEC-03/DIG-02/UI-02) => ABORT" \
  1 "keep_disk" "$TMP/rec-plan-keepdisk.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-shutdown.json" '.resource_changes[0].change.after.shutdown_before_deletion = true'
check_rec "REC: shutdown_before_deletion=true refused (SEC-03/DIG-02) => ABORT" \
  1 "shutdown_before_deletion" "$TMP/rec-plan-shutdown.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-shutdown-str.json" '.resource_changes[0].change.after.shutdown_before_deletion = "true"'
check_rec "REC: non-boolean shutdown_before_deletion refused => ABORT" \
  1 "shutdown_before_deletion" "$TMP/rec-plan-shutdown-str.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-cbd.json" '.configuration.root_module.resources[0].lifecycle.create_before_destroy = true'
check_rec "REC: create_before_destroy=true refused (SEC-03) => ABORT" \
  1 "create_before_destroy" "$TMP/rec-plan-cbd.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-ignore-pg.json" '.configuration.root_module.resources[0].lifecycle.ignore_changes = ["placement_group_id"]'
check_rec "REC: ignore_changes on placement_group_id refused (SEC-03) => ABORT" \
  1 "ignore_changes" "$TMP/rec-plan-ignore-pg.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-missing-srv-cfg.json" '.configuration.root_module.resources = [.configuration.root_module.resources[1]]'
check_rec "REC: missing hcloud_server.web config block fails closed => ABORT" \
  1 "configuration block missing" "$TMP/rec-plan-missing-srv-cfg.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-no-nic.json" 'del(.resource_changes[1])'
check_rec "REC: missing NIC create refused => ABORT" \
  1 "hcloud_server_network" "$TMP/rec-plan-no-nic.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-nic-ip-drift.json" '.resource_changes[1].change.after.ip = "10.0.1.19"'
check_rec "REC: NIC private IP mismatch refused (UI-02/SEC-03) => ABORT" \
  1 "hcloud_server_network" "$TMP/rec-plan-nic-ip-drift.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-wrong-vol.json" ".resource_changes[2].change.after.volume_id = ${REC_OTHER_VOL_ID}"
check_rec "REC: LUKS attachment wrong volume_id refused => ABORT" \
  1 "workspaces_luks" "$TMP/rec-plan-wrong-vol.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-automount.json" '.resource_changes[2].change.after.automount = true'
check_rec "REC: LUKS attachment automount=true refused => ABORT" \
  1 "automount" "$TMP/rec-plan-automount.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-att-bad-ref.json" '.configuration.root_module.resources[1].expressions.server_id = {constant_value: 200000003}'
check_rec "REC: LUKS attachment literal server_id config ref refused (DIG-02/UI-02) => ABORT" \
  1 "config ref" "$TMP/rec-plan-att-bad-ref.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-att-no-pd.json" '.configuration.root_module.resources[1].lifecycle.prevent_destroy = false'
check_rec "REC: LUKS attachment prevent_destroy=false refused (DIG-02/UI-02) => ABORT" \
  1 "prevent_destroy" "$TMP/rec-plan-att-no-pd.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-no-fw.json" 'del(.resource_changes[3])'
check_rec "REC: missing firewall update refused => ABORT" \
  1 "hcloud_firewall_attachment" "$TMP/rec-plan-no-fw.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-fw-drops-w2.json" '.resource_changes[3].change.after.server_ids = [null]'
check_rec "REC: firewall update dropping web-2 server_id refused (SEC-03/DIG-02/UI-02) => ABORT" \
  1 "hcloud_firewall_attachment" "$TMP/rec-plan-fw-drops-w2.json" "$TMP/rec-ev-ok.json"

for _rec_extra in \
  "web2|hcloud_server.web[\"${W2_REC_KEY}\"]|hcloud_server|[\"update\"]" \
  "luks_vol|hcloud_volume.workspaces_luks|hcloud_volume|[\"update\"]" \
  "key|doppler_secret.workspaces_luks_key|doppler_secret|[\"update\"]" \
  "dns|cloudflare_record.app|cloudflare_record|[\"update\"]" \
  "lb|cloudflare_load_balancer_pool.web_1[0]|cloudflare_load_balancer_pool|[\"update\"]" \
  "tunnel|cloudflare_zero_trust_tunnel_cloudflared_config.web|cloudflare_zero_trust_tunnel_cloudflared_config|[\"update\"]"; do
  IFS='|' read -r _elabel _eaddr _etype _eacts <<<"$_rec_extra"
  mk_rec_plan "$TMP/rec-plan-extra-${_elabel}.json" \
    ".resource_changes += [{\"address\":\"${_eaddr//\"/\\\"}\",\"type\":\"${_etype}\",\"change\":{\"actions\":${_eacts},\"before\":{},\"after\":{}}}]"
  check_rec "REC: out-of-scope ${_elabel} mutation refused => ABORT" \
    1 "out-of-scope" "$TMP/rec-plan-extra-${_elabel}.json" "$TMP/rec-ev-ok.json"
done

# Scratch-copy cmp -s mutation controls for web1_birth_gate_recovery_absent_create.
mutate_rec_sole "REC evidence inventory_source guard" \
  's/if ev.get("inventory_source") != "live_server_and_volume_inventory":/if False:/' \
  "$TMP/rec-plan-ok.json" "$TMP/rec-ev-configuration_only.json"

mk_rec_plan "$TMP/rec-plan-inscope-forget.json" \
  '.resource_changes += [{address:"hcloud_firewall_attachment.web",type:"hcloud_firewall_attachment",change:{actions:["forget"],before:{},after:null,after_unknown:{}}}]'
mutate_rec_sole "REC destroy/forget guard" \
  's/if \[\[ "\$rec_destroys" -ne 0 \]\]; then/if false; then/' \
  "$TMP/rec-plan-inscope-forget.json" "$TMP/rec-ev-ok.json"

mutate_rec_sole "REC create-time placement_group_id guard" \
  's/if \[\[ "\$rec_srv_pg_ok" -ne 1 \]\]; then/if false; then/' \
  "$TMP/rec-plan-wrong-pg.json" "$TMP/rec-ev-ok.json"

mutate_rec_sole "REC keep_disk=true guard" \
  's/if \[\[ "\$rec_srv_keepdisk_ok" -ne 1 \]\]; then/if false; then/' \
  "$TMP/rec-plan-keepdisk.json" "$TMP/rec-ev-ok.json"

mutate_rec_sole "REC automount=false guard" \
  's/if \[\[ "\$rec_att_automount_ok" -ne 1 \]\]; then/if false; then/' \
  "$TMP/rec-plan-automount.json" "$TMP/rec-ev-ok.json"

mutate_rec_sole "REC LUKS config ref guard" \
  's/if \[\[ "\$rec_att_ref_ok" -ne 1 \]\]; then/if false; then/' \
  "$TMP/rec-plan-att-bad-ref.json" "$TMP/rec-ev-ok.json"

mutate_rec_sole "REC LUKS prevent_destroy guard" \
  's/if \[\[ "\$rec_att_pd_ok" -ne 1 \]\]; then/if false; then/' \
  "$TMP/rec-plan-att-no-pd.json" "$TMP/rec-ev-ok.json"

mutate_rec_sole "REC firewall web-2 preservation guard" \
  's/if \[\[ "\$rec_fw_upd" -ne 1 || "\$rec_fw_w2_ok" -ne 1 \]\]; then/if false; then/' \
  "$TMP/rec-plan-fw-drops-w2.json" "$TMP/rec-ev-ok.json"

mutate_rec_sole "REC out-of-scope guard" \
  's/if \[\[ "\$rec_oos" -ne 0 \]\]; then/if false; then/' \
  "$TMP/rec-plan-extra-dns.json" "$TMP/rec-ev-ok.json"

mk_rec_plan "$TMP/rec-plan-empty-act.json" \
  '.resource_changes += [{address:"hcloud_volume.workspaces_luks",type:"hcloud_volume",change:{actions:[],before:{},after:null}}]'
mutate_rec_sole "REC preamble classifiable call" \
  's/^  plan_gate_assert_classifiable "web1_birth_gate_recovery_absent_create".*/  :/' \
  "$TMP/rec-plan-empty-act.json" "$TMP/rec-ev-ok.json"

# HARNESS ROW (Guard 2 row 6 + TDR-05 REC pins): the suite asserts its own CASE SET, by name.
_missing=""
for _req in \
  "G2 row 1: a volume born with format=ext4 => ABORT" \
  "G2 row 2: raw volume present but NO volume attachment => ABORT" \
  "G2 row 3: a fully-compliant web-1 birth request => ABORT (named refusal)" \
  "G2 row 4: a second created host after a compliant first => ABORT" \
  "G2 row 5: an EMPTY resource_changes array => ABORT (not a vacuous pass)" \
  "G2 row 7: MUST-PASS web-2 birth, raw volume with extra non-format attributes => PASS" \
  "G2 row 8: a raw volume entry with NO after_unknown key => ABORT (fail-closed)" \
  "G2 after-unknown-absent branch (layered — owns the rejection; neutering it hands off to 'raw (format-unknown)', never to PASS)" \
  "G2 raw-volume guard (arm is load-bearing — neutering it lets the bad plan through)" \
  "G2 web-1 refusal (arm is load-bearing — neutering it lets the bad plan through)" \
  "REC: happy absent-create recovery plan + complete fresh live evidence => PASS" \
  "REC: generic web_host_birth_gate still refuses web-1 on the recovery plan" \
  "REC: non-object truthy after_unknown=true fails closed (SEC-01/PAT-1) => ABORT" \
  "REC: keep_disk=false refused (SEC-03/DIG-02/UI-02) => ABORT" \
  "REC: firewall update dropping web-2 server_id refused (SEC-03/DIG-02/UI-02) => ABORT" \
  "REC: LUKS attachment literal server_id config ref refused (DIG-02/UI-02) => ABORT" \
  "REC: LUKS attachment prevent_destroy=false refused (DIG-02/UI-02) => ABORT" \
  "REC: expired recovery evidence refused (DIG-02) => ABORT"; do
  if ! grep -qxF -- "$_req" <<<"$_names"; then
    _missing+="${_req}; "
  fi
done
if [[ -n "$_missing" ]]; then
  fails=$((fails + 1))
  printf '  FAIL HARNESS: required Guard 2 / REC case(s) never ran: %s\n' "$_missing"
else
  printf '  ok   harness: all required Guard 2 and REC cases ran (case set asserted by name)\n'
fi

# ANTI-VACUITY FLOOR & COUNTER CONSERVATION (#6997 + ADR-193 + TDR-05).
CASES_FLOOR=125
_ran=$((passes + fails))
if [[ "$cases" -ne "$_ran" ]]; then
  fails=$((fails + 1))
  printf '  FAIL CONSERVATION: %s cases ran but %s verdicts were recorded (a pass/fail was dropped).\n' "$cases" "$_ran"
elif [[ "$cases" -lt "$CASES_FLOOR" ]]; then
  fails=$((fails + 1))
  printf '  FAIL ANTI-VACUITY: only %s cases ran, floor is %s. Arms were deleted, skipped, or the suite exited early.\n' "$cases" "$CASES_FLOOR"
else
  printf '  ok   anti-vacuity floor: %s cases ran, each recorded one verdict (floor %s)\n' "$cases" "$CASES_FLOOR"
fi

printf '\n=== %d passed, %d failed ===\n\n' "$passes" "$fails"
[[ "$fails" -eq 0 ]]
