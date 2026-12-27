#!/usr/bin/env bash
# Test suite for tests/scripts/lib/web-host-replace-gate.sh (#6969).
#
# THE SIBLING OF web-host-birth-gate.sh, AND ITS OPPOSITE BY CONTRACT. The birth gate
# requires exactly one host CREATE and permits NO destroys; this one requires exactly one
# host REPLACE (delete+create) of the requested key. Its header carries the warning that
# produced this file:
#
#   "Scoped host REPLACEMENT is a different operation with a different gate; it does not
#    borrow this one."
#
# So neither may ever be graded against the other's allow-set: a replace run through the
# birth gate aborts on the destroy arm (correct but useless), and a birth run through this
# gate aborts on the replace-cardinality arm.
#
# WHAT ACTUALLY PROTECTS PRODUCTION IS THE REJECT SET. `hcloud_server.web["web-1"]` is the
# singleton behind the app.soleur.ai A record with no failover partner and no load
# balancer, so the interesting question is never "does the happy plan pass?" but "what is
# the WORST plan this gate ACCEPTS?". Every arm below is a refusal and every refusal is
# mutation-proven in the battery at the end.

set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${DIR}/../.." && pwd)"
GATE="${ROOT}/tests/scripts/lib/web-host-replace-gate.sh"

TMP="$(mktemp -d)"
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
assert_fixture_dir "$TMP"
trap 'rm -rf "$TMP"' EXIT

passes=0
fails=0
# INDEPENDENT CASE COUNTER (ADR-193 #2): incremented AT THE CALL SITE (check / mutate_*),
# never inside pass()/fail(), so a neutered fail() cannot drop a row and its count together.
cases=0
# APPEND-ONLY TRANSCRIPT of every verdict (one "ok|name" / "FAIL|name" entry each). The instrument
# self-test below requires the helpers to move BOTH their counter and this ledger.
LEDGER=()
pass() { passes=$((passes + 1)); LEDGER+=("ok|$1"); printf '  ok   %s\n' "$1"; }
fail() {
  fails=$((fails + 1)); LEDGER+=("FAIL|$1")
  printf '  FAIL %s\n' "$1"; printf '       rc=%s\n' "${2:-?}"; printf '       out=%s\n' "${3:-}"
}

# shellcheck source=/dev/null
source "$GATE"

# ── Fixture builder ───────────────────────────────────────────────────────────────
# Synthesizes a `terraform show -json`-shaped plan document. Fixtures are SYNTHESIZED,
# never captured from a real plan (cq-test-fixtures-synthesized-only) — a captured
# terraform-show-json embeds .variables verbatim, including values declared sensitive.
#
# mk_plan <file> <json-array-of-resource_changes>
mk_plan() {
  local f="$1" changes="$2"
  assert_fixture_dir "$f"
  printf '{"format_version":"1.2","resource_changes":%s}\n' "$changes" > "$f"
}

# rc_entry <address> <type> <actions-json>
rc_entry() {
  printf '{"address":%s,"type":%s,"change":{"actions":%s,"before":{},"after":{}}}' \
    "$(printf '%s' "$1" | jq -R .)" "$(printf '%s' "$2" | jq -R .)" "$3"
}

# rc_noactions <address> <type>
#
# An entry with NO `.change.actions` key. Built through jq -R like its siblings rather than
# as an inline JSON literal: an inline literal has to escape the `["key"]` quotes through
# both the shell and printf, and getting that wrong yields a fixture malformed for a
# DIFFERENT reason than the one under test — which then "passes" the abort check while
# proving nothing about the shape guard.
rc_noactions() {
  printf '{"address":%s,"type":%s,"change":{"before":{},"after":{}}}' \
    "$(printf '%s' "$1" | jq -R .)" "$(printf '%s' "$2" | jq -R .)"
}

# rc_change <address> <type> <raw-json-.change>
#
# For malformed-`.change` fixtures: `.change` is emitted VERBATIM, so it can be a scalar, an
# array, a bare number — any shape the shape guard must refuse. Address and type still go
# through jq -R, so only the field under test is hand-written. Hand-escaping the whole entry
# through a printf format is how a fixture ends up malformed for a DIFFERENT reason than the
# one under test, which then "passes" the abort check while proving nothing.
rc_change() {
  printf '{"address":%s,"type":%s,"change":%s}' \
    "$(printf '%s' "$1" | jq -R .)" "$(printf '%s' "$2" | jq -R .)" "$3"
}

# rc_update <address> <type> <before-json> <after-json>
#
# An IN-PLACE update with both sides populated — the shape the reboot arm compares on two
# named attributes.
rc_update() {
  printf '{"address":%s,"type":%s,"change":{"actions":["update"],"before":%s,"after":%s}}' \
    "$(printf '%s' "$1" | jq -R .)" "$(printf '%s' "$2" | jq -R .)" "$3" "$4"
}

# The canonical happy plan for a scoped replace of <key>: the server replaced (delete+create)
# plus the three members whose recreation/update the replace ENTAILS.
#
# The NIC and the volume attachment both reference `hcloud_server.web[key].id`, which is
# ForceNew — a new server implies a new instance of each, by construction. The firewall
# attachment's `server_ids` is a plain updatable list over the whole for_each map, so it
# UPDATES rather than replaces.
#
# NOTE what is deliberately ABSENT: hcloud_volume.workspaces[key]. It is preserved by
# OMISSION from the -target set — an untargeted resource cannot be planned for destroy —
# so it appears in a real plan only as a no-op dependency, which the positive-action filter
# skips. Its named backstop below is redundant on purpose.
happy_changes() {
  local k="${1:-web-2}"
  printf '[%s,%s,%s,%s]' \
    "$(rc_entry "hcloud_server.web[\"${k}\"]" 'hcloud_server' '["delete","create"]')" \
    "$(rc_entry "hcloud_server_network.web[\"${k}\"]" 'hcloud_server_network' '["delete","create"]')" \
    "$(rc_entry "hcloud_volume_attachment.workspaces[\"${k}\"]" 'hcloud_volume_attachment' '["delete","create"]')" \
    "$(rc_entry 'hcloud_firewall_attachment.web' 'hcloud_firewall_attachment' '["update"]')"
}

check() {
  local name="$1" want_rc="$2" needle="$3" plan="$4" key="$5"
  local out rc
  cases=$((cases + 1))
  out="$(web_host_replace_gate "$plan" "$key" 2>&1)"; rc=$?
  # Bash pattern match, NOT a `printf ... | grep -q` pipe: under `pipefail` an early grep
  # match SIGPIPEs the producer (141) and the pipeline reports failure even though it
  # matched — a false negative that flakes only when the match lands early.
  if [[ "$rc" -eq "$want_rc" && "$out" == *"$needle"* ]]; then
    pass "$name"
  else
    fail "$name (want rc=$want_rc containing '$needle')" "$rc" "$out"
  fi
}

# ── INSTRUMENT SELF-TEST (check) ─────────────────────────────────────────────────────
# Every verdict in this file is owned by check()/check_arms(). A helper that always records a pass
# would leave every row green, and the case counter + conservation floor below cannot see it (a
# neutered helper still counts its case and still records one verdict). So drive check() ONCE with
# an input that MUST fail and ONCE with one that MUST pass, and require the failure/pass counter AND
# the append-only ledger to move. The result is reported with printf + exit, never through the
# helper under test, and the counters/ledger are then unwound so the self-test is not a case.
_st_instrument() { # <helper-name> <must-fail-cmd> <must-pass-cmd>
  local h="$1" p0 f0 c0 l0
  p0=$passes; f0=$fails; c0=$cases; l0=${#LEDGER[@]}
  eval "$2" >/dev/null 2>&1
  if [[ "$fails" -ne $((f0 + 1)) || "$passes" -ne "$p0" || "${#LEDGER[@]}" -ne $((l0 + 1)) || "${LEDGER[$l0]%%|*}" != "FAIL" ]]; then
    printf '[FATAL] instrument self-test: %s() did not record a FAIL (fail counter + ledger) for an input that must fail\n' "$h" >&2; exit 2
  fi
  eval "$3" >/dev/null 2>&1
  if [[ "$passes" -ne $((p0 + 1)) || "$fails" -ne $((f0 + 1)) || "${#LEDGER[@]}" -ne $((l0 + 2)) || "${LEDGER[$((l0 + 1))]%%|*}" != "ok" || "$cases" -ne $((c0 + 2)) ]]; then
    printf '[FATAL] instrument self-test: %s() did not record an ok (pass counter + ledger) for an input that must pass\n' "$h" >&2; exit 2
  fi
  passes=$p0; fails=$f0; cases=$c0; LEDGER=("${LEDGER[@]:0:$l0}")
}
mk_plan "$TMP/st-happy.json" "$(happy_changes web-2)"
_st_instrument check \
  'check "self-test" 1 "PASS" "$TMP/st-happy.json" "web-2"' \
  'check "self-test" 0 "PASS" "$TMP/st-happy.json" "web-2"'

printf '\n=== web-host-replace-gate ===\n\n'

# ── The one plan that must PASS ───────────────────────────────────────────────────
mk_plan "$TMP/happy.json" "$(happy_changes web-2)"
check "the requested host's scoped replace => PASS" 0 "PASS" "$TMP/happy.json" "web-2"
# ANCHORED ON THE PASS LINE'S OWN PHRASING, not the bare key: the status line printed on every
# invocation already contains `requested=web-2` and `replaced_addr=hcloud_server.web["web-2"]`,
# so a 'web-2' needle here would be satisfied by a run in which the PASS line said nothing
# about which host it authorized. Same defect as the passphrase anchor below, found by the
# same audit (cq-assert-anchor-not-bare-token).
check "the PASS line names the host it authorized" 0 'replace of hcloud_server.web["web-2"] permitted' "$TMP/happy.json" "web-2"

# A key that is neither web-1 nor web-2 must work identically — the gate is generic over
# var.web_hosts keys, not hardcoded to the host that motivated it (#6969 was web-2).
mk_plan "$TMP/happy-web3.json" "$(happy_changes web-3)"
check "the gate is generic over var.web_hosts keys => PASS for web-3" 0 "PASS" "$TMP/happy-web3.json" "web-3"

# ── REJECT: web-1, the LUKS-pinned host ───────────────────────────────────────────
#
# MEASURED TOPOLOGY, and it is the reason this arm exists rather than a key-conditional
# widening of the allow-set. web-1 is NOT "web-2 with a bigger blast radius":
#
#   1. hcloud_volume_attachment.workspaces_luks.server_id is hardcoded to
#      hcloud_server.web["web-1"].id (workspaces-luks.tf). server_id is ForceNew, so
#      replacing web-1 REQUIRES recreating that attachment — a member no other key has.
#      Omit it and the LUKS at-rest store boots UNATTACHED while the host reports healthy.
#   2. cloudflare_record.app.content is hcloud_server.web["web-1"].ipv4_address (dns.tf).
#      Replacing web-1 without re-pointing it leaves app.soleur.ai resolving to a destroyed
#      host — a total outage of the product.
#   3. every web-1-pinned terraform_data.* SSH provisioner pins connection.host to web-1
#      (22 measured 2026-10-02: 18 server.tf + 3 workspaces-luks.tf + 1 ci-ssh-key.tf; the old
#      "17" was server.tf-only and not a measurement); `-target` is upstream-only so none is
#      pulled into the plan, and a replaced web-1 leaves every one of them un-run against a dead IP.
#   4. DECISIVE, and not a plan property at all: /mnt/data pins BY-ID to
#      hcloud_volume.workspaces[key] — on web-1 the PLAINTEXT volume the 2026-07-23 cutover
#      SUPERSEDED — and nothing on a fresh boot opens the LUKS mapper (crypttab keyfile
#      `none` on the template path web-1 was built from; #6931's fresh-boot unlock path, ADR-263,
#      does not change web-1's by-id pin). A rebuilt web-1 boots healthy and
#      serves every worktree rolled back to 2026-07-23 while the live LUKS volume sits
#      attached and unopened.
#
#      An earlier revision of this suite asserted an "AMBIGUOUS `scsi-0HC_Volume_*` glob"
#      here, quoting a workspaces-luks.tf comment that went stale when #6604 pinned the
#      mount by-id. The needle below was re-anchored on the real hazard; the old one would
#      have kept passing against a rationale the codebase falsifies.
#
# (4) is invisible to ANY plan-shaped gate: it is a property of cloud-init, not of
# resource_changes. A gate that admitted web-1 would be certifying a safety it cannot
# observe. #6931 (fresh-boot guest-side LUKS path, ADR-263) is DONE. The remaining unblock
# conditions are key-conditional gate arms, a rehearsal and #6964 — NOT the ADR-119 mount pin,
# which already shipped. See ADR-148 §Alternatives.
mk_plan "$TMP/happy-web1.json" "$(happy_changes web-1)"
check "the LUKS-pinned host web-1 => ABORT (refused by name)" 1 "web-1" "$TMP/happy-web1.json" "web-1"
# ANCHORED ON THE DECISIVE HAZARD'S OWN WORDS. This asserted "AMBIGUOUS" until the review
# panel measured that ground false; a needle pinned to a rationale the codebase contradicts
# keeps passing while the message misleads the operator it exists for.
check "the web-1 refusal names the superseded-plaintext hazard" 1 "superseded by the 2026-07-23 LUKS cutover" "$TMP/happy-web1.json" "web-1"
check "the web-1 refusal names the real remaining unblock conditions (rehearsal, #6964) and says the arms are arms-only, not the shipped mount pin" 1 "arms-only and cannot observe any of the blockers above, so this still needs a rehearsal on a non-production host and #6964 first" "$TMP/happy-web1.json" "web-1"

# ── REJECT: no host key supplied ──────────────────────────────────────────────────
#
# A replace gate that does not check WHICH host is being replaced is a count check wearing
# a costume, and the count it performs would be satisfied by replacing web-1.
check "no host key => ABORT" 1 "no host key" "$TMP/happy.json" ""

# ── REJECT: unreadable input (fail-closed) ────────────────────────────────────────
check "a missing plan file => ABORT" 1 "not found" "$TMP/does-not-exist.json" "web-2"

printf 'this is not json at all\n' > "$TMP/garbage.json"
check "unparseable JSON => ABORT" 1 "unparseable" "$TMP/garbage.json" "web-2"

printf '{"format_version":"1.2"}\n' > "$TMP/no-changes-key.json"
check "a plan with no resource_changes array => ABORT" 1 "unparseable" "$TMP/no-changes-key.json" "web-2"

printf '{"format_version":"1.2","resource_changes":null}\n' > "$TMP/null-changes.json"
check "a NULL resource_changes => ABORT (not 'zero changes')" 1 "unparseable" "$TMP/null-changes.json" "web-2"

# An entry with no `.change.actions` array. jq's `null | index("delete")` returns null
# rather than erroring, so such an entry is silently DROPPED by every select — a resource
# that vanishes from the work-list instead of failing closed, which is precisely how a
# destroy the gate cannot see would ride along.
mk_plan "$TMP/noactions.json" "$(printf '[%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["delete","create"]')" \
  "$(rc_noactions 'hcloud_volume.workspaces["web-2"]' 'hcloud_volume')")"
check "an entry with non-array .change.actions => ABORT" 1 "unclassifiable" "$TMP/noactions.json" "web-2"

# ── REJECT: wrong replace cardinality ─────────────────────────────────────────────
#
# ZERO replaces is the "the host is not in state" case: `terraform plan -replace=<addr>` on
# an address absent from state exits 0 with no warning and plans a plain CREATE. That is a
# BIRTH, and it must go through the birth path's gate, which grades the additive contract.
# The fixture keeps the NIC/attachment/firewall members so this arm is the SOLE objection.
mk_plan "$TMP/zero-replaces.json" "$(printf '[%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["create"]')" \
  "$(rc_entry 'hcloud_firewall_attachment.web' 'hcloud_firewall_attachment' '["update"]')")"
check "a plain CREATE (host absent from state) => ABORT, not a silent birth" 1 "no host replace" "$TMP/zero-replaces.json" "web-2"

mk_plan "$TMP/two-replaces.json" "$(printf '[%s,%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["delete","create"]')" \
  "$(rc_entry 'hcloud_server.web["web-3"]' 'hcloud_server' '["delete","create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["delete","create"]')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["delete","create"]')" \
  "$(rc_entry 'hcloud_firewall_attachment.web' 'hcloud_firewall_attachment' '["update"]')")"
check "two host replaces => ABORT (one authorization replaces one host)" 1 "expected exactly 1" "$TMP/two-replaces.json" "web-2"

# ── REJECT: the wrong host ────────────────────────────────────────────────────────
#
# THE ARM THAT MAKES THIS GATE WORTH HAVING. A count-only check passes a plan that replaces
# exactly one host that is not the one requested, and a mis-scoped -target replacing web-1
# reads identical to a correct web-2 replace in every count-based arm.
mk_plan "$TMP/wrong-identity.json" "$(printf '[%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-3"]' 'hcloud_server' '["delete","create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-3"]' 'hcloud_server_network' '["delete","create"]')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-3"]' 'hcloud_volume_attachment' '["delete","create"]')" \
  "$(rc_entry 'hcloud_firewall_attachment.web' 'hcloud_firewall_attachment' '["update"]')")"
check "a replace of a host other than the requested one => ABORT" 1 "IDENTITY MISMATCH" "$TMP/wrong-identity.json" "web-2"

# ── REJECT: the named preserve backstops ──────────────────────────────────────────
#
# All three targets are OUTSIDE the allow-set, so out_of_scope already refuses them. These
# arms are INTENTIONALLY REDUNDANT: they exist for the error text an operator reads
# mid-abort. "an address you did not authorize changed" is true and tells nobody that the
# workspace store was about to be destroyed.
mk_plan "$TMP/vol-destroy.json" "$(printf '[%s,%s]' \
  "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
  "$(rc_entry 'hcloud_volume.workspaces["web-2"]' 'hcloud_volume' '["delete"]')")"
check "a destroy of the host's workspaces volume => ABORT (named)" 1 "workspaces volume" "$TMP/vol-destroy.json" "web-2"

mk_plan "$TMP/luks-vol-destroy.json" "$(printf '[%s,%s]' \
  "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
  "$(rc_entry 'hcloud_volume.workspaces_luks' 'hcloud_volume' '["delete"]')")"
check "a destroy of the LUKS at-rest volume => ABORT (named)" 1 "LUKS" "$TMP/luks-vol-destroy.json" "web-2"

# A rotated passphrase luksFormat/luksOpens a NEW header on the fresh boot, STRANDING the
# existing at-rest data behind it while the host boots and reports healthy. Both the
# random_password and the doppler_secret that carries it must show zero positive actions.
#
# ANCHORED ON THE ARM'S OWN PROSE, never the bare word "passphrase": the gate's status line
# prints `luks_passphrase_touched=N` on EVERY invocation, so a "passphrase" needle is
# satisfied by a run in which this arm never fired. The mutation battery caught exactly
# that — the layered case reported the arm as un-owned because the status line kept the
# needle alive after the arm was neutered (cq-assert-anchor-not-bare-token).
PASSPHRASE_ARM='opens a NEW header'
mk_plan "$TMP/passphrase-rotate.json" "$(printf '[%s,%s]' \
  "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
  "$(rc_entry 'random_password.workspaces_luks' 'random_password' '["delete","create"]')")"
check "a LUKS passphrase rotation => ABORT (named)" 1 "$PASSPHRASE_ARM" "$TMP/passphrase-rotate.json" "web-2"

mk_plan "$TMP/passphrase-secret.json" "$(printf '[%s,%s]' \
  "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
  "$(rc_entry 'doppler_secret.workspaces_luks_key' 'doppler_secret' '["update"]')")"
check "an update to the LUKS passphrase SECRET => ABORT (named)" 1 "$PASSPHRASE_ARM" "$TMP/passphrase-secret.json" "web-2"

# ── REJECT: a reboot-forcing update on another live host ──────────────────────────
#
# Reachable BECAUSE hcloud_firewall_attachment.web is a fleet singleton over
# `[for h in hcloud_server.web : h.id]` — it MUST ride the replace (else the fresh host
# boots naked on its public IPv4), but targeting it drags every web host into the plan,
# web-1 included. A server_type delta on web-1 then power-cycles the sole live origin
# behind app.soleur.ai, with a replace count of exactly 1 and correct identity.
mk_plan "$TMP/reboot.json" "$(printf '[%s,%s]' \
  "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
  "$(rc_update 'hcloud_server.web["web-1"]' 'hcloud_server' '{"server_type":"cx33","placement_group_id":1}' '{"server_type":"cpx42","placement_group_id":1}')")"
check "a reboot-forcing update on another live host => ABORT" 1 "reboot-forcing" "$TMP/reboot.json" "web-2"

# ── REJECT: anything outside the four-member allow-set ────────────────────────────
mk_plan "$TMP/out-of-scope.json" "$(printf '[%s,%s]' \
  "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
  "$(rc_entry 'cloudflare_ruleset.waf_custom' 'cloudflare_ruleset' '["update"]')")"
check "a Cloudflare ruleset riding along => ABORT (out of scope)" 1 "out-of-scope" "$TMP/out-of-scope.json" "web-2"

# The apex A record is NOT in the allow-set. On a non-web-1 replace it is a genuine no-op
# (its content is web-1's address), so any POSITIVE action on it means the plan is
# re-pointing production DNS as a side effect of replacing a standby.
mk_plan "$TMP/cf-record.json" "$(printf '[%s,%s]' \
  "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
  "$(rc_entry 'cloudflare_record.app' 'cloudflare_record' '["update"]')")"
check "a change to the apex A record on a standby replace => ABORT" 1 "out-of-scope" "$TMP/cf-record.json" "web-2"

# EXACT-EQUALITY membership, not substring. `contains`/`inside` would let the bare
# for_each map address satisfy the keyed member and wave the entire fleet through.
mk_plan "$TMP/bare-map.json" "$(printf '[%s,%s]' \
  "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
  "$(rc_entry 'hcloud_server.web' 'hcloud_server' '["update"]')")"
check "the bare for_each map address does NOT satisfy the keyed member" 1 "out-of-scope" "$TMP/bare-map.json" "web-2"

# A no-op / read entry outside the allow-set must NOT abort — the volume rides in as a
# no-op dependency of the targeted attachment on every real plan, and a gate that refused
# it would refuse every correct replace. That is an outage dressed as a safety feature.
mk_plan "$TMP/noop-dep.json" "$(printf '[%s,%s,%s]' \
  "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
  "$(rc_entry 'hcloud_volume.workspaces["web-2"]' 'hcloud_volume' '["no-op"]')" \
  "$(rc_entry 'data.hcloud_image.snapshot' 'hcloud_image' '["read"]')")"
check "no-op and read entries outside the allow-set do NOT false-abort" 0 "PASS" "$TMP/noop-dep.json" "web-2"

# ── REJECT: the DETECTION-layer vacuities (added at review; all were PASSing) ──────
#
# Every one of these was a plan the gate ACCEPTED, and none was caught by the original
# 12-mutation battery — because that battery mutated only the bash `if [[ ]]` arms and never
# touched the ~90-line jq block that computes the counters. The decision logic was covered;
# the DETECTION logic was not. Each fixture below is the input that proved an arm blind.

# A SCALAR .change. jq raises on `.change.actions` and exits 5; `if jq -e ...; then` read that
# error as "no offenders", and the counting filter's `.change.actions?` dropped the same entry
# from every select. MEASURED PASSing before the shape guard became a positive assertion.
mk_plan "$TMP/scalar-change.json" "$(printf '[%s,%s]' \
  "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
  "$(rc_change 'hcloud_volume.workspaces["web-2"]' 'hcloud_volume' '"delete"')")"
check "a SCALAR .change (destroys the workspaces volume) => ABORT" 1 "unclassifiable" "$TMP/scalar-change.json" "web-2"

# The same shape at every other JSON type, because one malformed fixture only ever proved one.
for _shape in '0' 'true' '["delete"]' '"x"'; do
  mk_plan "$TMP/badchange.json" "$(printf '[%s,%s]' \
    "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
    "$(rc_change 'hcloud_volume.workspaces_luks' 'hcloud_volume' "$_shape")")"
  check "a .change of type ${_shape} => ABORT (fail-closed)" 1 "unclassifiable" "$TMP/badchange.json" "web-2"
done

# NESTED actions: `[["delete"]]` passes a bare `type=="array"` check, then compares an array to
# a string in every `any(. == "delete")` — false forever.
mk_plan "$TMP/nested-actions.json" "$(printf '[%s,%s]' \
  "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
  "$(rc_change 'hcloud_volume.workspaces_luks' 'hcloud_volume' '{"actions":[["delete"]]}')")"
check "a NESTED .change.actions ([[\"delete\"]]) => ABORT" 1 "unclassifiable" "$TMP/nested-actions.json" "web-2"

# An UNKNOWN verb. The filter was an allow-list of create/update/delete/forget, so anything
# terraform grows next was classified INERT — the fail-open direction, and the comment claimed
# the opposite. Now a deny-list of the two known-inert verbs.
mk_plan "$TMP/unknown-verb.json" "$(printf '[%s,%s]' \
  "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
  "$(rc_entry 'hcloud_volume.workspaces_luks' 'hcloud_volume' '["destroy"]')")"
check "an UNKNOWN action verb is NOT treated as inert => ABORT" 1 "out-of-scope" "$TMP/unknown-verb.json" "web-2"

# `forget` had ZERO instances anywhere in the suite, yet appears in four gate predicates.
# A forgotten volume is state divergence the next apply resolves destructively.
mk_plan "$TMP/forget.json" "$(printf '[%s,%s]' \
  "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
  "$(rc_entry 'hcloud_volume.workspaces["web-2"]' 'hcloud_volume' '["forget"]')")"
check "a FORGET on the workspaces volume => ABORT (named)" 1 "workspaces volume" "$TMP/forget.json" "web-2"

# out_of_scope discriminating a DELETE. Every out-of-scope fixture used ["update"], and the two
# ["delete"] fixtures targeted addresses with named backstops that fire first — so no assertion
# anywhere exercised the `delete` verb in this filter. This address has NO named backstop.
mk_plan "$TMP/oos-delete.json" "$(printf '[%s,%s]' \
  "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces_luks' 'hcloud_volume_attachment' '["delete"]')")"
check "a DELETE of the LUKS attachment (no named backstop) => ABORT" 1 "out-of-scope" "$TMP/oos-delete.json" "web-2"

# The firewall requirement arm's DISCRIMINATION. hcloud_firewall_attachment.web is INSIDE the
# allow-set, so out_of_scope structurally cannot see it: the exact-equality predicate is the
# only thing between "the fleet firewall attachment is destroyed" and a PASS.
mk_plan "$TMP/fw-delete.json" "$(printf '[%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["delete","create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["delete","create"]')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["delete","create"]')" \
  "$(rc_entry 'hcloud_firewall_attachment.web' 'hcloud_firewall_attachment' '["delete"]')")"
check "the fleet firewall attachment DESTROYED => ABORT (not 'requirement met')" 1 "hcloud_firewall_attachment" "$TMP/fw-delete.json" "web-2"

# A sibling host's NIC must not ride along. NOTE WHAT THIS DOES AND DOES NOT PROVE, because the
# first version of this comment overclaimed: it does NOT independently prove the nic arm is
# KEY-scoped. Measured — type-scoping the arm (dropping the ["<key>"] from its address match)
# leaves the whole suite green, because any sibling address is out-of-scope BY CONSTRUCTION, so
# out_of_scope owns the rejection either way. The key-scoping is LAYERED behind out_of_scope and
# cannot be discriminated by any plan fixture; the parity test is what pins the arm's address
# shape. This case is still a real regression guard for the layered behaviour — it is just not
# the sole-guard proof the label claimed.
mk_plan "$TMP/sibling-nic.json" "$(printf '[%s,%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["delete","create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-3"]' 'hcloud_server_network' '["create"]')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["delete","create"]')" \
  "$(rc_entry 'hcloud_firewall_attachment.web' 'hcloud_firewall_attachment' '["update"]')")"
check "a SIBLING host's NIC in the plan => ABORT (out_of_scope owns this; see note)" 1 "out-of-scope" "$TMP/sibling-nic.json" "web-2"

# ── REJECT: the requirement arms (dangerous by OMISSION) ──────────────────────────
#
# Every arm above is a PROHIBITION — it constrains what the plan may ALSO do, never what it
# must do. The allow-set cannot express a requirement: it says these addresses are
# PERMITTED to change, not that they must. A prohibition-only gate accepts a plan whose
# only entry is the server replace, and each omission below has already shipped as an
# incident on a sibling path.
mk_plan "$TMP/no-nic.json" "$(printf '[%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["delete","create"]')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["delete","create"]')" \
  "$(rc_entry 'hcloud_firewall_attachment.web' 'hcloud_firewall_attachment' '["update"]')")"
check "the server replaced with NO private NIC => ABORT (#6416)" 1 "hcloud_server_network" "$TMP/no-nic.json" "web-2"

mk_plan "$TMP/no-attach.json" "$(printf '[%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["delete","create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["delete","create"]')" \
  "$(rc_entry 'hcloud_firewall_attachment.web' 'hcloud_firewall_attachment' '["update"]')")"
check "the server replaced with NO volume attachment => ABORT (silent data loss)" 1 "hcloud_volume_attachment" "$TMP/no-attach.json" "web-2"

mk_plan "$TMP/no-firewall.json" "$(printf '[%s,%s,%s]' \
  "$(rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' '["delete","create"]')" \
  "$(rc_entry 'hcloud_server_network.web["web-2"]' 'hcloud_server_network' '["delete","create"]')" \
  "$(rc_entry 'hcloud_volume_attachment.workspaces["web-2"]' 'hcloud_volume_attachment' '["delete","create"]')")"
check "the server replaced with NO firewall re-attach => ABORT (naked public IP)" 1 "hcloud_firewall_attachment" "$TMP/no-firewall.json" "web-2"

# ── THE KEYED ARMS FOR web-1 (#9356) ──────────────────────────────────────────────
#
# THESE FIXTURES ARE ARMS-ONLY AND CERTIFY NOTHING ABOUT WEB-1 SAFETY. A web-1 replace entails
# three blockers no plan can show: the by-id /mnt/data pin to the SUPERSEDED plaintext volume,
# the web-1-pinned terraform_data SSH provisioners (not in a -target plan), and -target being
# upstream-only. The arms exist so a later relaxing change is graded against them; the REFUSAL
# at the top of the gate is what keeps web-1 out, and it stays first and intact (CPO condition 1).
#
# The arms are reachable only with the refusal constant cleared. `check_arms` clears it INSIDE a
# subshell so the override never leaks into the rest of the suite; `check` (no override) is
# used wherever the refusal must be seen intact.
#
# mk_w1 <file> <att-entry|-> <apex-entry|-> [extra-entry|-] [prior-luks-id|none] [content-refs-json|none]
LUKS_ID="9356001"
OTHER_LUKS_ID="9356002"
APEX_B='{"name":"app","type":"A","proxied":true,"ttl":1,"zone_id":"zone1","content":"192.0.2.10","id":"rec1"}'
APEX_A='{"name":"app","type":"A","proxied":true,"ttl":1,"zone_id":"zone1","content":"192.0.2.99","id":"rec1"}'
REFS_OK='["hcloud_server.web[\"web-1\"].ipv4_address","hcloud_server.web[\"web-1\"]","hcloud_server.web"]'

# rc_att <actions-json> <volume-id-json>
rc_att() {
  printf '{"address":"hcloud_volume_attachment.workspaces_luks","type":"hcloud_volume_attachment","change":{"actions":%s,"before":{},"after":{"volume_id":%s}}}' "$1" "$2"
}
# rc_apex <actions-json> <before-json> <after-json> <after_unknown-json>
rc_apex() {
  printf '{"address":"cloudflare_record.app","type":"cloudflare_record","change":{"actions":%s,"before":%s,"after":%s,"after_unknown":%s}}' "$1" "$2" "$3" "$4"
}
mk_w1() {
  local f="$1" att="$2" apex="$3" extra="${4:--}" prior="${5:-$LUKS_ID}" refs="${6:-$REFS_OK}"
  assert_fixture_dir "$f"
  local entries
  entries="$(happy_changes web-1 | sed 's/^\[//; s/\]$//')"
  [[ "$att" != "-" ]] && entries="${entries},${att}"
  [[ "$apex" != "-" ]] && entries="${entries},${apex}"
  [[ "$extra" != "-" ]] && entries="${entries},${extra}"
  jq -n --argjson c "[${entries}]" --arg id "$prior" --argjson refs "${refs/none/null}" '
    {format_version: "1.2", resource_changes: $c}
    + (if $id == "none" then {} else {prior_state: {values: {root_module: {resources: [{address: "hcloud_volume.workspaces_luks", values: {id: $id}}]}}}} end)
    + (if $refs == null then {} else {configuration: {root_module: {resources: [{address: "cloudflare_record.app", expressions: {content: {references: $refs}}}]}}} end)' > "$f"
}

# check_arms <name> <want_rc> <needle> <plan> [key]  — the refusal constant cleared in a SUBSHELL.
check_arms() {
  local name="$1" want_rc="$2" needle="$3" plan="$4" key="${5:-web-1}"
  local out rc
  cases=$((cases + 1))
  out="$( _WEB_HOST_REPLACE_LUKS_PINNED_KEY=""; web_host_replace_gate "$plan" "$key" 2>&1 )"; rc=$?
  if [[ "$rc" -eq "$want_rc" && "$out" == *"$needle"* ]]; then
    pass "$name"
  else
    fail "$name (want rc=$want_rc containing '$needle')" "$rc" "$out"
  fi
}

ATT_OK="$(rc_att '["delete","create"]' "$LUKS_ID")"
APEX_OK="$(rc_apex '["update"]' "$APEX_B" "$APEX_A" '{}')"
W1_PASS='replace of hcloud_server.web["web-1"] permitted'
ARM_ATT='does NOT create hcloud_volume_attachment.workspaces_luks onto the LUKS volume'
ARM_APEX='cloudflare_record.app is not updated in place'

# ── INSTRUMENT SELF-TEST (check_arms): see the check() block above ───────────────────
mk_w1 "$TMP/st-w1.json" "$ATT_OK" "$APEX_OK"
_st_instrument check_arms \
  'check_arms "self-test" 1 "$W1_PASS" "$TMP/st-w1.json"' \
  'check_arms "self-test" 0 "$W1_PASS" "$TMP/st-w1.json"'

# H2 — MUST-PASS (arms-only fixture, NOT a safety claim) -------------------------
mk_w1 "$TMP/w1-complete.json" "$ATT_OK" "$APEX_OK"
check_arms "H2: an arms-complete web-1 plan with the refusal cleared => PASS (arms-only fixture, not a safety claim)" 0 "$W1_PASS" "$TMP/w1-complete.json"
check_arms "H2: the PASS names the keyed arms it evaluated" 0 "keyed arms for web-1: luks_attachment_recreated_onto_prior_volume=1 apex_record_repointed_in_place=1" "$TMP/w1-complete.json"

# A differently ordered, key-reshuffled equivalent of the same plan: order must not matter.
jq -S '.resource_changes |= reverse' "$TMP/w1-complete.json" > "$TMP/w1-reordered.json"
check_arms "H2: a differently ordered equivalent plan JSON => PASS" 0 "$W1_PASS" "$TMP/w1-reordered.json"

# Provider id typing: the volume id is a string in state and an integer in the attachment.
mk_w1 "$TMP/w1-attstr.json" "$(rc_att '["create"]' "\"$LUKS_ID\"")" "$APEX_OK"
check_arms "a string-typed attachment volume_id equal to the prior id => PASS (string vs integer)" 0 "$W1_PASS" "$TMP/w1-attstr.json"

# An unknown-after-apply content with the source reference present (the real replace shape).
mk_w1 "$TMP/w1-unknown.json" "$ATT_OK" "$(rc_apex '["update"]' "$APEX_B" '{"name":"app","type":"A","proxied":true,"ttl":1,"zone_id":"zone1","id":"rec1"}' '{"content":true}')"
check_arms "apex content unknown-after-apply, sourced from the replaced server => PASS" 0 "$W1_PASS" "$TMP/w1-unknown.json"

# A provider-computed attribute dropped from `after` (marked unknown) is tolerated.
mk_w1 "$TMP/w1-computed.json" "$ATT_OK" "$(rc_apex '["update"]' '{"name":"app","type":"A","proxied":true,"ttl":1,"zone_id":"zone1","content":"192.0.2.10","modified_on":"t0"}' '{"name":"app","type":"A","proxied":true,"ttl":1,"zone_id":"zone1","content":"192.0.2.99"}' '{"modified_on":true}')"
check_arms "a computed attribute unknown-after-apply on the apex record is tolerated => PASS" 0 "$W1_PASS" "$TMP/w1-computed.json"

# Refusal intact (CPO condition 1): the SAME complete plan, refusal active, no override.
check "CPO 1: a COMPLETE web-1 plan still ABORTS while the refusal is active (arms are inert)" 1 "REFUSES it by name" "$TMP/w1-complete.json" "web-1"

# Guard 4 rows 1 / 2 / 2b -------------------------------------------------------
mk_w1 "$TMP/w1-no-att.json" "-" "$APEX_OK"
check_arms "row 1: the LUKS attachment absent => ABORT" 1 "$ARM_ATT" "$TMP/w1-no-att.json"
mk_w1 "$TMP/w1-att-delete.json" "$(rc_att '["delete"]' "$LUKS_ID")" "$APEX_OK"
check_arms "the LUKS attachment only DELETED (never created) => ABORT" 1 "$ARM_ATT" "$TMP/w1-att-delete.json"
mk_w1 "$TMP/w1-no-apex.json" "$ATT_OK" "-"
check_arms "row 2: the apex record absent => ABORT" 1 "$ARM_APEX" "$TMP/w1-no-apex.json"
mk_w1 "$TMP/w1-apex-dc.json" "$ATT_OK" "$(rc_apex '["delete","create"]' "$APEX_B" "$APEX_A" '{}')"
check_arms "row 2b: a delete+create of the apex record (an outage window) => ABORT" 1 "$ARM_APEX" "$TMP/w1-apex-dc.json"
mk_w1 "$TMP/w1-apex-noop.json" "$ATT_OK" "$(rc_apex '["no-op"]' "$APEX_B" "$APEX_B" '{}')"
check_arms "an apex record that is a no-op (stale, not re-pointed) => ABORT" 1 "$ARM_APEX" "$TMP/w1-apex-noop.json"

# Row 3: the LUKS volume in the keyed allow-set. An UPDATE is not a delete, so no named
# backstop objects: out_of_scope is the SOLE objection.
mk_w1 "$TMP/w1-luksvol-update.json" "$ATT_OK" "$APEX_OK" "$(rc_entry 'hcloud_volume.workspaces_luks' 'hcloud_volume' '["update"]')"
check_arms "row 3: an UPDATE of hcloud_volume.workspaces_luks stays out of scope => ABORT" 1 "out-of-scope" "$TMP/w1-luksvol-update.json"
mk_w1 "$TMP/w1-luksvol-delete.json" "$ATT_OK" "$APEX_OK" "$(rc_entry 'hcloud_volume.workspaces_luks' 'hcloud_volume' '["delete"]')"
check_arms "a DELETE of the LUKS volume under the arms key stays a named prohibition => ABORT" 1 "LUKS at-rest volume" "$TMP/w1-luksvol-delete.json"
mk_w1 "$TMP/w1-ptvol-delete.json" "$ATT_OK" "$APEX_OK" "$(rc_entry 'hcloud_volume.workspaces["web-1"]' 'hcloud_volume' '["delete"]')"
check_arms "a DELETE of web-1's plaintext backstop volume under the arms key => ABORT (named)" 1 "workspaces volume" "$TMP/w1-ptvol-delete.json"
mk_w1 "$TMP/w1-pw.json" "$ATT_OK" "$APEX_OK" "$(rc_entry 'random_password.workspaces_luks' 'random_password' '["delete","create"]')"
check_arms "a passphrase rotation under the arms key stays a prohibition => ABORT" 1 "$PASSPHRASE_ARM" "$TMP/w1-pw.json"
mk_w1 "$TMP/w1-webkey.json" "$ATT_OK" "$APEX_OK" "$(rc_entry 'doppler_secret.workspaces_luks_web_key' 'doppler_secret' '["update"]')"
check_arms "an update of the web-class key copy under the arms key => ABORT (named)" 1 "$PASSPHRASE_ARM" "$TMP/w1-webkey.json"
mk_w1 "$TMP/w1-webpw.json" "$ATT_OK" "$APEX_OK" "$(rc_entry 'random_password.workspaces_luks_web' 'random_password' '["update"]')"
check_arms "an update of the web-class passphrase (#9377) under the arms key => ABORT (named)" 1 "$PASSPHRASE_ARM" "$TMP/w1-webpw.json"

# Ordering: the arms run AFTER every prohibition. A plan that is missing the apex arm AND
# destroys the LUKS volume must be refused for the DESTROY, never reported as an arm gap.
mk_w1 "$TMP/w1-order.json" "$ATT_OK" "-" "$(rc_entry 'hcloud_volume.workspaces_luks' 'hcloud_volume' '["delete"]')"
check_arms "ordering: a prohibition outranks a missing arm (the destroy is named, not the apex gap)" 1 "LUKS at-rest volume" "$TMP/w1-order.json"

# Row 5: the arms are for the arms key ONLY. A web-2 plan that carries web-1's two members is out of
# scope; the base allow-set must not widen for any other key.
w2_plan_with_w1_members() {
  printf '[%s,%s,%s]' "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" "$ATT_OK" "$APEX_OK"
}
mk_plan "$TMP/w2-w1members.json" "$(w2_plan_with_w1_members)"
check "row 5: a web-2 plan that creates the LUKS attachment and re-points the apex record => ABORT" 1 "out-of-scope" "$TMP/w2-w1members.json" "web-2"
mk_plan "$TMP/w2-attonly.json" "$(printf '[%s,%s]' "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" "$ATT_OK")"
check "row 5: a web-2 plan that creates only the LUKS attachment => ABORT" 1 "out-of-scope" "$TMP/w2-attonly.json" "web-2"
mk_plan "$TMP/w2-webkey.json" "$(printf '[%s,%s]' "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" "$(rc_entry 'doppler_secret.workspaces_luks_web_key' 'doppler_secret' '["update"]')")"
check "an update of the web-class key copy on a web-2 replace => ABORT (named)" 1 "$PASSPHRASE_ARM" "$TMP/w2-webkey.json" "web-2"
mk_plan "$TMP/w2-webpw.json" "$(printf '[%s,%s]' "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" "$(rc_entry 'random_password.workspaces_luks_web' 'random_password' '["delete","create"]')")"
check "a REPLACE of the web-class passphrase (#9377) on a web-2 replace => ABORT (named)" 1 "$PASSPHRASE_ARM" "$TMP/w2-webpw.json" "web-2"

# ── EMPTY actions arrays (data-integrity, pre-existing, newly relied on by #9377) ───────────────────
# `[] | any(...)` is false and `[] - ["no-op","read"] | length > 0` is false, so an entry with `"actions": []`
# (before populated, after null: the SHAPE of a destroy) scored zero in every arm and PASSED. The shape guard
# now demands a NON-EMPTY array. Each guarded address below must ABORT as unclassifiable: the web-class
# passphrase, web-1's LUKS volume, and this host's workspaces volume.
for _ea in 'random_password.workspaces_luks_web|random_password' 'doppler_secret.workspaces_luks_web_key|doppler_secret' \
           'hcloud_volume.workspaces_luks|hcloud_volume' 'hcloud_volume.workspaces["web-2"]|hcloud_volume'; do
  _ea_addr="${_ea%%|*}"; _ea_type="${_ea##*|}"
  mk_plan "$TMP/empty-actions.json" "$(printf '[%s,%s]' \
    "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
    "$(rc_entry "$_ea_addr" "$_ea_type" '[]')")"
  check "an entry at ${_ea_addr} with EMPTY .change.actions (a destroy-shaped entry) => ABORT (unclassifiable, entry named)" 1 "unclassifiable plan entry: ${_ea_addr} has no" "$TMP/empty-actions.json" "web-2"
done

# ── INDEXED passphrase addresses are NOT normalized here, and need not be ──────────────────────────────
# The destroy-guard counter strips an index/module prefix (luks_passphrase_base) because it names addresses
# by exact match with no allow-set behind it. THIS gate has an exact-match ALLOW-set: an indexed or module-
# prefixed address of a passphrase resource is not in it, so out_of_scope aborts it. Pinned so that widening
# the allow-set to a prefix or index form cannot open the door silently.
for _ia in 'random_password.workspaces_luks_web["web-2"]|random_password' 'doppler_secret.workspaces_luks_web_key[0]|doppler_secret' \
           'module.x.random_password.workspaces_luks_web|random_password'; do
  _ia_addr="${_ia%%|*}"; _ia_type="${_ia##*|}"
  mk_plan "$TMP/indexed-pw.json" "$(printf '[%s,%s]' \
    "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
    "$(rc_entry "$_ia_addr" "$_ia_type" '["delete","create"]')")"
  check "an INDEXED/module-prefixed passphrase address (${_ia_addr}) replaced on a web-2 replace => ABORT (out-of-scope)" 1 "out-of-scope" "$TMP/indexed-pw.json" "web-2"
done

# ── The operator-facing passphrase ABORT names the whole set, and the counter counts delete/forget ────
# PASSPHRASE_ARM alone ('opens a NEW header') survived removing the pair names from the message. Pin the
# parenthetical in full: dropping any one of the four addresses reds this row. The status-line needle
# `luks_passphrase_touched=1` is the OBSERVABLE a mutant that drops `delete` or `forget` from the counter
# changes (1 -> 0): the verdict itself stays ABORT because out_of_scope also fires.
PASSPHRASE_NAMES='(random_password.workspaces_luks / doppler_secret.workspaces_luks_key / doppler_secret.workspaces_luks_web_key / random_password.workspaces_luks_web)'
check "the passphrase ABORT names all four addresses (web-class key copy update)" 1 "$PASSPHRASE_NAMES" "$TMP/w2-webkey.json" "web-2"
check "the passphrase ABORT names all four addresses (web-class passphrase replace)" 1 "$PASSPHRASE_NAMES" "$TMP/w2-webpw.json" "web-2"
for _v in '["delete"]' '["forget"]'; do
  mk_plan "$TMP/pw-verb.json" "$(printf '[%s,%s]' \
    "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
    "$(rc_entry 'random_password.workspaces_luks_web' 'random_password' "$_v")")"
  check "a ${_v} of the web-class passphrase is COUNTED (luks_passphrase_touched=1), not just out-of-scope" 1 "luks_passphrase_touched=1" "$TMP/pw-verb.json" "web-2"
done
mk_plan "$TMP/pw-noop.json" "$(printf '[%s,%s]' \
  "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
  "$(rc_entry 'random_password.workspaces_luks_web' 'random_password' '["no-op"]')")"
check "a no-op of the web-class passphrase is not counted (luks_passphrase_touched=0) and the replace PASSES" 0 "luks_passphrase_touched=0" "$TMP/pw-noop.json" "web-2"

# Row 6: an apex entry with no `actions`.
mk_w1 "$TMP/w1-apex-noactions.json" "$ATT_OK" "$(rc_noactions 'cloudflare_record.app' 'cloudflare_record')"
check_arms "row 6: an apex entry missing .change.actions => ABORT (unclassifiable)" 1 "unclassifiable" "$TMP/w1-apex-noactions.json"

# Row 7: the apex update must CHANGE content and nothing else.
mk_w1 "$TMP/w1-apex-same.json" "$ATT_OK" "$(rc_apex '["update"]' "$APEX_B" "$APEX_B" '{}')"
check_arms "row 7: an apex update whose content does not change => ABORT" 1 "$ARM_APEX" "$TMP/w1-apex-same.json"
for _attr in 'proxied:false' 'ttl:300' 'name:"www"' 'zone_id:"zone2"' 'type:"CNAME"'; do
  _k="${_attr%%:*}"; _v="${_attr#*:}"
  _a="$(jq -c --arg k "$_k" --argjson v "$_v" '.[$k] = $v' <<<"$APEX_A")"
  mk_w1 "$TMP/w1-apex-attr.json" "$ATT_OK" "$(rc_apex '["update"]' "$APEX_B" "$_a" '{}')"
  check_arms "row 7: the apex update also changes ${_k} => ABORT" 1 "$ARM_APEX" "$TMP/w1-apex-attr.json"
done
mk_w1 "$TMP/w1-apex-extra.json" "$ATT_OK" "$(rc_apex '["update"]' "$APEX_B" "$(jq -c '. + {comment:"x"}' <<<"$APEX_A")" '{}')"
check_arms "row 7: the apex update introduces an attribute absent before => ABORT" 1 "$ARM_APEX" "$TMP/w1-apex-extra.json"
# A NON-named attribute present on BOTH sides must be equal too (the `$b[$n] == $a[$n]` clause). The five
# loop rows above all name an attribute the first clause already pins, so they cannot see this clause.
for _attr in 'comment:"old":"new"' 'modified_on:"t0":"t1"' 'allow_overwrite:false:true' 'tags:["a"]:["b"]'; do
  IFS=: read -r _k _bv _av <<<"$_attr"
  _bb="$(jq -c --arg k "$_k" --argjson v "$_bv" '.[$k] = $v' <<<"$APEX_B")"
  _aa="$(jq -c --arg k "$_k" --argjson v "$_av" '.[$k] = $v' <<<"$APEX_A")"
  mk_w1 "$TMP/w1-apex-nonnamed.json" "$ATT_OK" "$(rc_apex '["update"]' "$_bb" "$_aa" '{}')"
  check_arms "row 7: the apex update changes the NON-named attribute ${_k} (present on both sides) => ABORT" 1 "$ARM_APEX" "$TMP/w1-apex-nonnamed.json"
done
# `proxied` is one of the five REQUIRED-present names: unknown-after-apply or absent on either side aborts
# (a provider-computed stamp would be tolerated, but flipping the record out of / into Cloudflare proxying
# unobserved is the one attribute that must never be tolerated).
mk_w1 "$TMP/w1-apex-proxied-unk.json" "$ATT_OK" "$(rc_apex '["update"]' "$APEX_B" "$(jq -c 'del(.proxied)' <<<"$APEX_A")" '{"proxied":true}')"
check_arms "row 7: apex proxied unknown-after-apply (absent from after) => ABORT" 1 "$ARM_APEX" "$TMP/w1-apex-proxied-unk.json"
mk_w1 "$TMP/w1-apex-proxied-nobefore.json" "$ATT_OK" "$(rc_apex '["update"]' "$(jq -c 'del(.proxied)' <<<"$APEX_B")" "$(jq -c 'del(.proxied)' <<<"$APEX_A")" '{}')"
check_arms "row 7: apex proxied absent on BOTH sides => ABORT" 1 "$ARM_APEX" "$TMP/w1-apex-proxied-nobefore.json"
mk_w1 "$TMP/w1-apex-nullcontent.json" "$ATT_OK" "$(rc_apex '["update"]' "$APEX_B" "$(jq -c '.content = null' <<<"$APEX_A")" '{}')"
check_arms "row 7: the apex content nulled => ABORT" 1 "$ARM_APEX" "$TMP/w1-apex-nullcontent.json"

# The content must be SOURCED from the replaced server: after_unknown.content is true for ANY replace.
mk_w1 "$TMP/w1-apex-foreign.json" "$ATT_OK" "$(rc_apex '["update"]' "$APEX_B" '{"name":"app","type":"A","proxied":true,"ttl":1,"zone_id":"zone1","id":"rec1"}' '{"content":true}')" - "$LUKS_ID" '["var.origin_ip"]'
check_arms "apex content sourced from a variable, not the replaced server => ABORT" 1 "$ARM_APEX" "$TMP/w1-apex-foreign.json"
mk_w1 "$TMP/w1-apex-sibling.json" "$ATT_OK" "$APEX_OK" - "$LUKS_ID" '["hcloud_server.web[\"web-2\"].ipv4_address","hcloud_server.web[\"web-2\"]"]'
check_arms "apex content sourced from a SIBLING host => ABORT" 1 "$ARM_APEX" "$TMP/w1-apex-sibling.json"
mk_w1 "$TMP/w1-apex-bare.json" "$ATT_OK" "$APEX_OK" - "$LUKS_ID" '["hcloud_server.web"]'
check_arms "apex content referencing only the bare for_each map => ABORT" 1 "$ARM_APEX" "$TMP/w1-apex-bare.json"
mk_w1 "$TMP/w1-apex-noconfig.json" "$ATT_OK" "$APEX_OK" - "$LUKS_ID" none
check_arms "a plan with no configuration section (source unprovable) => ABORT, fail-closed" 1 "$ARM_APEX" "$TMP/w1-apex-noconfig.json"

# Row 8: the attachment must go back onto the prior state's LUKS volume.
mk_w1 "$TMP/w1-att-other.json" "$(rc_att '["delete","create"]' "$OTHER_LUKS_ID")" "$APEX_OK"
check_arms "row 8: the attachment recreated onto a DIFFERENT volume id => ABORT" 1 "$ARM_ATT" "$TMP/w1-att-other.json"
mk_w1 "$TMP/w1-att-unknownvol.json" "$(printf '{"address":"hcloud_volume_attachment.workspaces_luks","type":"hcloud_volume_attachment","change":{"actions":["delete","create"],"before":{},"after":{},"after_unknown":{"volume_id":true}}}')" "$APEX_OK"
check_arms "the attachment's volume id unknown-after-apply (volume being replaced) => ABORT" 1 "$ARM_ATT" "$TMP/w1-att-unknownvol.json"
mk_w1 "$TMP/w1-noprior.json" "$ATT_OK" "$APEX_OK" - none
check_arms "no prior-state LUKS volume id recorded (cannot prove the volume) => ABORT, fail-closed" 1 "$ARM_ATT" "$TMP/w1-noprior.json"

# ── MUTATION SECTION ──────────────────────────────────────────────────────────────
#
# AC4. Reading a gate and believing its arms are load-bearing is exactly the confidence
# this section exists to refuse. The birth gate's own history is the precedent: it carried
# a DUPLICATED allow-set whose second copy, when a member was deleted from it, left the
# suite fully green — guarded by nothing. So each arm is neutered in turn and the suite
# must go red for it.
#
# Two contracts, because they are genuinely different:
#   mutate_and_check — SOLE guard. Neutering it makes the plan PASS.
#   mutate_layered   — LAYERED guard. Neutering it hands the rejection to a named
#                      fallback arm, never to PASS. It earns its place by OWNING the
#                      message and by surviving a future widening of the fallback.

# mutate_and_check <label> <sed-expr> <plan> <key>
mutate_and_check() {
  local label="$1" sed_expr="$2" plan="$3" key="$4" pre="${5:-:}"
  local mutated out rc
  cases=$((cases + 1))
  mutated="$TMP/mutated-gate.sh"
  sed "$sed_expr" "$GATE" > "$mutated"
  # NON-VACUITY FLOOR. A sed expression that matches nothing produces a byte-identical
  # copy, the "mutated" gate still rejects, and the assertion passes while proving the
  # exact opposite of what it claims. This is the check that makes the battery meaningful.
  if cmp -s "$mutated" "$GATE"; then
    fail "$label — the mutation matched NOTHING in the gate (byte-identical copy); the guard is missing or the sed expression drifted." "n/a" "no textual change"
    return
  fi
  out="$(bash -c "source '$mutated'; $pre; web_host_replace_gate '$plan' '$key'" 2>&1)"; rc=$?
  if [[ "$rc" -eq 0 ]]; then
    pass "$label (sole guard — neutering it ACCEPTS the dangerous plan)"
  else
    fail "$label — neutering the guard still rejected; it is not the sole arm for this fixture (reclassify as layered)" "$rc" "$out"
  fi
}

# mutate_layered <label> <sed-expr> <plan> <key> <own-signature> <fallback-signature>
mutate_layered() {
  local label="$1" sed_expr="$2" plan="$3" key="$4" own="$5" fallback="$6" pre="${7:-:}"
  local mutated base out rc
  cases=$((cases + 1))
  mutated="$TMP/mutated-layered.sh"
  sed "$sed_expr" "$GATE" > "$mutated"
  if cmp -s "$mutated" "$GATE"; then
    fail "$label — the mutation matched NOTHING in the gate (byte-identical copy); the guard is missing or the sed expression drifted." "n/a" "no textual change"
    return
  fi
  # POSITIVE CONTROL: the UNMUTATED gate must reject this plan via THIS arm. Without it, an
  # arm that never fired for this fixture would still satisfy "own signature absent" and the
  # case would pass without ever exercising the guard.
  base="$( eval "$pre"; web_host_replace_gate "$plan" "$key" 2>&1 )"
  if [[ "$base" != *"$own"* ]]; then
    fail "$label — the unmutated gate did not reject this plan via the '$own' arm; the fixture does not exercise it." "n/a" "$base"
    return
  fi
  out="$(bash -c "source '$mutated'; $pre; web_host_replace_gate '$plan' '$key'" 2>&1)"; rc=$?
  if [[ "$rc" -eq 1 && "$out" != *"$own"* && "$out" == *"$fallback"* ]]; then
    pass "$label (layered — owns the rejection; neutering it hands off to '$fallback', never to PASS)"
  else
    fail "$label — layered contract broken (want rc=1, '$own' absent, '$fallback' present)" "$rc" "$out"
  fi
}

# mutate_must_reject <label> <sed-expr> <plan> <key> <needle> [pre]
#
# The inverse contract: the mutated gate must REJECT a plan the unmutated gate PASSES. It proves
# the suite would notice a mutation that makes the gate refuse a correct plan (the arms demanded
# for every key, so a web-2 replace would abort). Same non-vacuity floors as the others.
mutate_must_reject() {
  local label="$1" sed_expr="$2" plan="$3" key="$4" needle="$5" pre="${6:-:}"
  local mutated base out rc
  cases=$((cases + 1))
  mutated="$TMP/mutated-reject.sh"
  sed "$sed_expr" "$GATE" > "$mutated"
  if cmp -s "$mutated" "$GATE"; then
    fail "$label — the mutation matched NOTHING in the gate (byte-identical copy)." "n/a" "no textual change"
    return
  fi
  base="$( eval "$pre"; web_host_replace_gate "$plan" "$key" 2>&1 )"; rc=$?
  if [[ "$base" != *"PASS"* ]]; then
    fail "$label — the unmutated gate does not PASS this plan; the fixture is not a must-pass control." "n/a" "$base"
    return
  fi
  out="$(bash -c "source '$mutated'; $pre; web_host_replace_gate '$plan' '$key'" 2>&1)"; rc=$?
  if [[ "$rc" -eq 1 && "$out" == *"$needle"* ]]; then
    pass "$label (the mutated gate REFUSES the correct plan — the suite's must-pass row would go red)"
  else
    fail "$label — the mutated gate did not refuse with '$needle'" "$rc" "$out"
  fi
}

# SOLE: the web-1 refusal. Nothing else objects to a well-formed web-1 replace plan — the
# allow-set is keyed on the REQUESTED host, so every address in it is in scope when the
# request IS web-1. Neuter this arm and the gate authorizes replacing the sole live origin.
# Graded on the COMPLETE arms plan ($TMP/w1-complete.json), not the arms-less happy-web1.json: with the keyed
# arms in place an arms-less web-1 plan is ALSO rejected by the arms once the refusal is removed,
# which would reclassify this guard as layered and hide the "arms became the relaxation path"
# mutation (Guard 4 row 4). The refusal must be the SOLE thing between a complete plan and PASS.
mutate_and_check "web-1 refusal (arms complete: the arms must not become the relaxation path)" 's/if \[\[ "\$host_key" == "\$_WEB_HOST_REPLACE_LUKS_PINNED_KEY" \]\]; then/if false; then/' \
  "$TMP/w1-complete.json" "web-1"

# SOLE: the actions-shape guard. Measured, not reasoned about — the birth gate's equivalent
# looked layered behind numeric counter-validation and was not.
mutate_and_check "actions-shape guard" 's/^    echo "web_host_replace_gate: ABORT — unclassifiable.*/    return 0/' \
  "$TMP/noactions.json" "web-2"

# LAYERED: the replace-cardinality arm. Classified SOLE on first writing and MEASURED
# otherwise — with zero replaces the identity arm reads an empty replaced_addr, which can
# never equal the requested address, so it catches the plain-CREATE fixture too. The
# cardinality arm still earns its place: it OWNS the message, and the message is the one
# an operator can act on ("the host is not in state; use web-host-create"), where the
# identity fallback would report a mismatch against an empty address. Recorded rather than
# quietly re-pointed, because "I reasoned it was the only arm" is precisely the belief this
# battery exists to refuse.
mutate_layered "replace-cardinality guard" 's/if \[\[ "\$replaced" -ne 1 \]\]; then/if false; then/' \
  "$TMP/zero-replaces.json" "web-2" "no host replace" "IDENTITY MISMATCH"

# SOLE: the three requirement arms. No prohibition can catch a MISSING member — that is the
# whole point of adding them — so each fixture is dangerous by OMISSION and each mutation
# must let it through.
mutate_and_check "NIC requirement arm" 's/if \[\[ "\$nic" -lt 1 \]\]; then/if false; then/' \
  "$TMP/no-nic.json" "web-2"
mutate_and_check "volume-attachment requirement arm" 's/if \[\[ "\$vatt" -lt 1 \]\]; then/if false; then/' \
  "$TMP/no-attach.json" "web-2"
mutate_and_check "firewall requirement arm" 's/if \[\[ "\$fw" -lt 1 \]\]; then/if false; then/' \
  "$TMP/no-firewall.json" "web-2"

# SOLE: the out-of-scope arm. The Cloudflare ruleset is in nobody else's jurisdiction.
mutate_and_check "out-of-scope guard" 's/if \[\[ "\$oos" -ne 0 \]\]; then/if false; then/' \
  "$TMP/out-of-scope.json" "web-2"

# LAYERED: identity. A replace of web-3 on a web-2 dispatch is both an identity mismatch and
# out of scope. Identity runs first and owns the message; the allow-set is the backstop.
mutate_layered "identity guard" 's/if \[\[ "\$replaced_addr" != "\$want_addr" \]\]; then/if false; then/' \
  "$TMP/wrong-identity.json" "web-2" "IDENTITY MISMATCH" "out-of-scope"

# LAYERED: the three named preserve backstops. Each target is out of the allow-set, so
# out_of_scope is the fallback — these arms exist for the operator-legible message.
mutate_layered "workspaces-volume backstop" 's/if \[\[ "\$wvd" -ne 0 \]\]; then/if false; then/' \
  "$TMP/vol-destroy.json" "web-2" "workspaces volume" "out-of-scope"
mutate_layered "LUKS-volume backstop" 's/if \[\[ "\$lvd" -ne 0 \]\]; then/if false; then/' \
  "$TMP/luks-vol-destroy.json" "web-2" "LUKS at-rest volume" "out-of-scope"
mutate_layered "LUKS-passphrase backstop" 's/if \[\[ "\$lpt" -ne 0 \]\]; then/if false; then/' \
  "$TMP/passphrase-rotate.json" "web-2" "$PASSPHRASE_ARM" "out-of-scope"

mk_plan "$TMP/empty-actions.json" "$(printf '[%s,%s]' \
  "$(happy_changes web-2 | sed 's/^\[//; s/\]$//')" \
  "$(rc_entry 'random_password.workspaces_luks_web' 'random_password' '[]')")"
mutate_and_check "empty-actions guard: the length>0 clause (a destroy-shaped web-class passphrase entry passes without it)" \
  '/^ *and (\.change\.actions | length) > 0$/d' \
  "$TMP/empty-actions.json" "web-2"

# LAYERED: the reboot arm. A web-1 power-cycle is both a reboot and out of scope today. The
# arm earns its place by naming the consequence, and by surviving a future widening of the
# allow-set that would silence the backstop but not it.
mutate_layered "reboot guard" 's/if \[\[ "\$reboot" -ne 0 \]\]; then/if false; then/' \
  "$TMP/reboot.json" "web-2" "reboot-forcing" "out-of-scope"

# ── GUARD 4: the keyed arms (#9356) ───────────────────────────────────────────────
#
# Every row neuters ONE guard in a copy of the gate and requires the suite to notice. The arms
# are reachable only with the refusal cleared, so each runs under the same subshell override the
# fixtures use ($PRE); row 4 (the refusal) runs WITHOUT it, which is the point of that row.
PRE='_WEB_HOST_REPLACE_LUKS_PINNED_KEY=""'

# Row 1 / 2: each requirement arm is SOLE. No prohibition can see a MISSING member.
mutate_and_check "row 1: LUKS-attachment requirement arm" 's/if \[\[ "\$latt" -lt 1 \]\]; then/if false; then/' \
  "$TMP/w1-no-att.json" "web-1" "$PRE"
mutate_and_check "row 2: apex-record requirement arm" 's/if \[\[ "\$apex" -lt 1 \]\]; then/if false; then/' \
  "$TMP/w1-no-apex.json" "web-1" "$PRE"

# Row 2b: the apex actions must be EXACTLY ["update"].
mutate_and_check "row 2b: apex actions widened to accept delete+create" \
  's/select(.change.actions == \["update"\]) # arm:apex-actions/select(.change.actions | index("update") or index("create")) # arm:apex-actions/' \
  "$TMP/w1-apex-dc.json" "web-1" "$PRE"

# Row 3: hcloud_volume.workspaces_luks added to the keyed allow-set.
mutate_and_check "row 3: the LUKS volume added to the keyed allow-set" \
  's/^      "cloudflare_record.app"$/      "cloudflare_record.app",\n      "hcloud_volume.workspaces_luks"/' \
  "$TMP/w1-luksvol-update.json" "web-1" "$PRE"

# Row 4 is the existing "web-1 refusal" mutation above, graded on the COMPLETE arms plan.

# Row 5: the keyed allow-set applied to every key (a web-2 plan carrying web-1's members passes),
# and, inversely, the arms DEMANDED of every key (a correct web-2 replace aborts).
mutate_and_check "row 5a: the keyed allow-set applied to key web-2" \
  's/if \$k == \$akey then allow_arms else \[\] end/if true then allow_arms else [] end/' \
  "$TMP/w2-w1members.json" "web-2"
mutate_must_reject "row 5b: the keyed ARMS demanded of every key (a correct web-2 replace aborts)" \
  's/if \[\[ "\$host_key" == "\$_WEB_HOST_REPLACE_LUKS_ARMS_KEY" \]\]; then/if true; then/' \
  "$TMP/happy.json" "web-2" "$ARM_ATT"

# Row 6: the shape guard is the sole thing that sees an apex entry without actions.
mutate_and_check "row 6: actions-shape guard (an apex entry with no actions)" \
  's/^    echo "web_host_replace_gate: ABORT — unclassifiable.*/    return 0/' \
  "$TMP/w1-apex-noactions.json" "web-1" "$PRE"

# Row 7: content change, other-attribute change and content source each have their own line.
mutate_and_check "row 7a: apex content-must-change predicate" \
  's/.*# arm:apex-content$/                | select(true)/' \
  "$TMP/w1-apex-same.json" "web-1" "$PRE"
_PROXIED_FLIP="$TMP/w1-apex-proxied.json"
mk_w1 "$_PROXIED_FLIP" "$ATT_OK" "$(rc_apex '["update"]' "$APEX_B" "$(jq -c '.proxied = false' <<<"$APEX_A")" '{}')"
mutate_and_check "row 7b: apex other-attributes-unchanged predicate" \
  's/.*# arm:apex-attrs$/                | select(true)/' \
  "$_PROXIED_FLIP" "web-1" "$PRE"
mutate_and_check "row 7b2: apex non-named-attribute equality clause neutered (a changed comment passes)" \
  's/ or \$b\[\$n\] == \$a\[\$n\])$/ or true)/' \
  "$TMP/w1-apex-nonnamed.json" "web-1" "$PRE"
mutate_and_check "row 7b3: the whole before-keys clause removed (a changed comment passes)" \
  '/and all((\$b | keys_unsorted)\[\]/d' \
  "$TMP/w1-apex-nonnamed.json" "web-1" "$PRE"
mutate_and_check "row 7b4: proxied dropped from the five required-present names (unknown-after proxied passes)" \
  's/\["name", "type", "proxied", "ttl", "zone_id"\]/["name", "type", "ttl", "zone_id"]/' \
  "$TMP/w1-apex-proxied-unk.json" "web-1" "$PRE"
mutate_and_check "row 7c: apex content-sourced-from-the-replaced-server predicate" \
  's/.*# arm:apex-source$/                | select(true)/' \
  "$TMP/w1-apex-foreign.json" "web-1" "$PRE"

# Row 8: the attachment must return onto the prior state's LUKS volume.
mutate_and_check "row 8: attachment volume-id equals the prior state's LUKS volume id" \
  's/.*# arm:luks-volume-id$/                | select(true)/' \
  "$TMP/w1-att-other.json" "web-1" "$PRE"

# H1 — HARNESS: remove the whole keyed block. A plan missing an arm must then PASS, which proves
# the suite's fixtures reach the arms and would go red if the block were gone.
mutate_and_check "H1: the whole keyed-arms block removed (arms-less gate passes an arm-less web-1 plan)" \
  's/if \[\[ "\$host_key" == "\$_WEB_HOST_REPLACE_LUKS_ARMS_KEY" \]\]; then/if false; then/' \
  "$TMP/w1-no-apex.json" "web-1" "$PRE"

# The web-class key copy (#9377) joins the passphrase prohibition. Layered over out_of_scope (it is
# in nobody's allow-set), and it earns its place by naming the consequence.
mutate_layered "luks_passphrase_touched names the web-class key copy" \
  's/ or \.address == "doppler_secret\.workspaces_luks_web_key"//' \
  "$TMP/w2-webkey.json" "web-2" "$PASSPHRASE_ARM" "out-of-scope"

# The NEW web-class passphrase generator (#9377 decision A1) joins the same prohibition, proven the same way.
mutate_layered "luks_passphrase_touched names the web-class passphrase random_password.workspaces_luks_web" \
  's/ or \.address == "random_password\.workspaces_luks_web"//' \
  "$TMP/w2-webpw.json" "web-2" "$PASSPHRASE_ARM" "out-of-scope"

# ── OPT-IN WEB-1 PHASE F, PHASE R & 21-PHASE RECOVERY CLASSIFIER (Ref #14081) ───────
#
# Generic web_host_replace_gate above remains 100% untouched and refuses web-1 outright.
# These opt-in functions grade Phase F singleton LUKS attachment detach, Phase R 4-member
# web-1 replacement (with create-time placement, automount=false, keep_disk=true, and
# Terraform 1.10 nested empty after_unknown skeletons), and canonical 21-phase recovery
# classification. All fixtures are 100% synthesized (200000001+ / 300000001+ / 400000001+,
# private IP 10.0.1.12, single-quoted web-1 key).
printf '\n=== opt-in web1 Phase F / Phase R / 21-phase recovery classifier ===\n\n'

W1_SYN='web-1'
W2_SYN='web-2'
SYN_OLD_SID='200000001'
SYN_W2_SID='200000002'
SYN_NEW_SID='200000003'
SYN_VOL_ID='300000001'
SYN_OTHER_VOL_ID='300000002'
SYN_PG_ID='400000001'
SYN_OTHER_PG_ID='400000002'
SYN_B2_SHA='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
SYN_Q4_SHA='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'
SYN_F_SHA='cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc'

IFS=$'\t' read -r TS_OLD TS_START TS_COL TS_EXPIRED TS_FUTURE TS_VALID TS_TTL25H < <(python3 -I - <<'PY'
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

write_syn_json() {
  local f="$1" body="$2"
  assert_fixture_dir "$f"
  printf '%s\n' "$body" > "$f"
}

check_optin() {
  local name="$1" want_rc="$2" needle="$3" fn="$4"; shift 4
  local out rc
  cases=$((cases + 1))
  out="$("$fn" "$@" 2>&1)"; rc=$?
  if [[ "$rc" -eq "$want_rc" && "$out" == *"$needle"* ]]; then
    pass "$name"
  else
    fail "$name (want rc=$want_rc containing '$needle')" "$rc" "$out"
  fi
}

check_optin_sete() {
  local name="$1" want_rc="$2" needle="$3" fn="$4"; shift 4
  local out rc args_q="" a
  cases=$((cases + 1))
  for a in "$@"; do args_q+=" $(printf '%q' "$a")"; done
  out="$(bash -c "set -euo pipefail; source $(printf '%q' "$GATE"); ${fn}${args_q}" 2>&1)"; rc=$?
  if [[ "$rc" -eq "$want_rc" && "$out" == *"$needle"* ]]; then
    pass "$name"
  else
    fail "$name (want rc=$want_rc containing '$needle')" "$rc" "$out"
  fi
}

check_optin_xtrace() {
  local name="$1" fn="$2"; shift 2
  local out rc args_q="" a
  cases=$((cases + 1))
  for a in "$@"; do args_q+=" $(printf '%q' "$a")"; done
  out="$(bash -c "source $(printf '%q' "$GATE"); set -x; ${fn}${args_q}" 2>&1)"; rc=$?
  if [[ "$rc" -eq 78 && "$out" == *"xtrace"* ]]; then
    pass "$name"
  else
    fail "$name (want rc=78 containing 'xtrace')" "$rc" "$out"
  fi
}

mutate_optin_sole() {
  local label="$1" sed_expr="$2" fn="$3"; shift 3
  local mutated base out rc args_q="" a
  cases=$((cases + 1))
  mutated="$TMP/mutated-optin-gate.sh"
  assert_fixture_dir "$mutated"
  sed "$sed_expr" "$GATE" > "$mutated"
  if cmp -s "$mutated" "$GATE"; then
    fail "$label — mutation matched NOTHING in gate (byte-identical copy)" "n/a" "no textual change"
    return
  fi
  base="$("$fn" "$@" 2>&1)"; rc=$?
  if [[ "$rc" -eq 0 ]]; then
    fail "$label — unmutated gate already returned rc=0; fixture is not a reject case" "$rc" "$base"
    return
  fi
  for a in "$@"; do args_q+=" $(printf '%q' "$a")"; done
  out="$(bash -c "source $(printf '%q' "$mutated"); ${fn}${args_q}" 2>&1)"; rc=$?
  if [[ "$rc" -eq 0 ]]; then
    pass "$label (opt-in sole guard — neutering it accepts the unsafe input)"
  else
    fail "$label — neutering guard still rejected" "$rc" "$out"
  fi
}

# ── Phase F: singleton LUKS attachment detach ─────────────────────────────────────
mk_q4_exit() {
  local f="$1" overrides="${2:-}"
  [[ -n "$overrides" ]] || overrides='{}'
  assert_fixture_dir "$f"
  jq -cn \
    --arg host "$W1_SYN" \
    --arg vol "$SYN_VOL_ID" \
    --arg old "$SYN_OLD_SID" \
    --arg b2 "$SYN_B2_SHA" \
    --arg q4 "$SYN_Q4_SHA" \
    --arg t_start "$TS_START" \
    --arg t_off "$TS_COL" \
    --arg t_val "$TS_VALID" \
    --argjson ov "$overrides" '
    {
      expected_host: $host,
      bundle_id: "q4-exit-bundle-001",
      bundle_sha256: $q4,
      b2_bundle_id: "b2-boundary-001",
      b2_bundle_sha256: $b2,
      started_at: $t_start,
      actual_off_at: $t_off,
      valid_until: $t_val,
      offhost_positive_controls_passed: true,
      active_writers: 0,
      containers_stopped: true,
      sync_completed: true,
      unmount_completed: true,
      cryptclose_completed: true,
      mapper_path: "/dev/mapper/workspaces",
      mountpoint_active: false,
      mapper_active: false,
      provider_status: "off",
      acpi_only: false,
      bounded_poll_only: false,
      volume_delete_protection: true,
      direct_argv_used: false,
      volume_id: ($vol | tonumber),
      old_server_id: ($old | tonumber)
    } + $ov' > "$f"
}

mk_phase_f_plan() {
  local f="$1" actions="${2:-[\"delete\"]}" vol_id="${3:-$SYN_VOL_ID}" extra="${4:-[]}"
  assert_fixture_dir "$f"
  jq -cn --argjson acts "$actions" --arg vol "$vol_id" --argjson extra "$extra" '
    {
      format_version: "1.2",
      resource_changes: ([
        {
          address: "hcloud_volume_attachment.workspaces_luks",
          type: "hcloud_volume_attachment",
          change: {
            actions: $acts,
            before: { volume_id: ($vol | tonumber), server_id: 200000001, automount: false },
            after: null,
            after_unknown: {}
          }
        }
      ] + $extra)
    }' > "$f"
}

mk_q4_exit "$TMP/q4-exit-ok.json"
mk_phase_f_plan "$TMP/phase-f-ok.json"
check_optin "Phase F: happy singleton LUKS attachment delete with canonical Q4-exit => PASS" \
  0 "PASS" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-ok.json" "$SYN_VOL_ID"

check_optin_xtrace "Phase F: xtrace enabled => ABORT rc 78" \
  web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-ok.json" "$SYN_VOL_ID"

# No-op / read entries alongside the single delete must PASS.
mk_phase_f_plan "$TMP/phase-f-noop.json" '["delete"]' "$SYN_VOL_ID" "$(jq -cn --arg w1 "$W1_SYN" '[
  {address: "hcloud_volume.workspaces_luks", type: "hcloud_volume", change: {actions: ["no-op"], before: {}, after: {}}},
  {address: ("hcloud_server.web[\"" + $w1 + "\"]"), type: "hcloud_server", change: {actions: ["no-op"], before: {}, after: {}}},
  {address: "data.hcloud_image.base", type: "hcloud_image", change: {actions: ["read"], before: null, after: {}}}
]')"
check_optin "Phase F: no-op and read dependencies alongside delete => PASS" \
  0 "PASS" web1_replace_gate_phase_f "$TMP/phase-f-noop.json" "$TMP/q4-exit-ok.json" "$SYN_VOL_ID"

# Q4-exit evidence refusals (canonical schema + freshness + B2-only + strict JSON).
mk_q4_exit "$TMP/q4-exit-b2only.json" '{"stage":"B2","boundary":"B2","b2_only":true}'
check_optin "Phase F: B2-only evidence refused => ABORT" \
  1 "Q4-exit" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-b2only.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-same-sha.json" "{\"bundle_sha256\":\"${SYN_B2_SHA}\"}"
check_optin "Phase F: Q4-exit reusing B2 bundle_sha256 => ABORT" \
  1 "b2-bundle-reused" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-same-sha.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-same-bid.json" '{"bundle_id":"b2-boundary-001"}'
check_optin "Phase F: Q4-exit reusing B2 bundle_id => ABORT" \
  1 "b2-bundle-id-reused" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-same-bid.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-running.json" '{"provider_status":"running"}'
check_optin "Phase F: provider_status != off => ABORT" \
  1 "provider-not-off" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-running.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-acpi.json" '{"acpi_only":true}'
check_optin "Phase F: acpi_only=true refused => ABORT" \
  1 "acpi-only-refused" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-acpi.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-poll.json" '{"bounded_poll_only":true}'
check_optin "Phase F: bounded_poll_only=true refused => ABORT" \
  1 "bounded-poll-only-refused" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-poll.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-offhost.json" '{"offhost_positive_controls_passed":false}'
check_optin "Phase F: offhost_positive_controls_passed=false refused => ABORT" \
  1 "offhost-controls-failed" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-offhost.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-sync.json" '{"sync_completed":false}'
check_optin "Phase F: sync_completed=false refused => ABORT" \
  1 "sync-not-completed" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-sync.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-unmount.json" '{"unmount_completed":false}'
check_optin "Phase F: unmount_completed=false refused => ABORT" \
  1 "unmount-not-completed" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-unmount.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-cryptclose.json" '{"cryptclose_completed":false}'
check_optin "Phase F: cryptclose_completed=false refused => ABORT" \
  1 "cryptclose-not-completed" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-cryptclose.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-direct-argv.json" '{"direct_argv_used":true}'
check_optin "Phase F: direct_argv_used=true refused => ABORT" \
  1 "direct-argv-refused" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-direct-argv.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-wrong-host.json" "{\"expected_host\":\"${W2_SYN}\"}"
check_optin "Phase F: wrong expected_host refused => ABORT" \
  1 "wrong-host" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-wrong-host.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-mapper.json" '{"mapper_active":true}'
check_optin "Phase F: mapper_active=true refused => ABORT" \
  1 "mapper-active" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-mapper.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-unprotected.json" '{"volume_delete_protection":false}'
check_optin "Phase F: volume_delete_protection=false refused => ABORT" \
  1 "volume-unprotected" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-unprotected.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-writers.json" '{"active_writers":1}'
check_optin "Phase F: active_writers=1 refused => ABORT" \
  1 "active-writers-nonzero" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-writers.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-expired.json" "{\"started_at\":\"${TS_OLD}\",\"actual_off_at\":\"${TS_OLD}\",\"valid_until\":\"${TS_EXPIRED}\"}"
check_optin "Phase F: expired Q4-exit evidence refused => ABORT" \
  1 "evidence-expired" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-expired.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-future.json" "{\"actual_off_at\":\"${TS_FUTURE}\"}"
check_optin "Phase F: future-dated actual_off_at (> +5m) refused => ABORT" \
  1 "actual-off-in-future" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-future.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-ttl25h.json" "{\"valid_until\":\"${TS_TTL25H}\"}"
check_optin "Phase F: Q4-exit TTL > 24h refused => ABORT" \
  1 "ttl-exceeds-24h" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-ttl25h.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-wrong-oldsid.json" "{\"old_server_id\":${SYN_NEW_SID}}"
check_optin "Phase F: attachment before.server_id mismatch vs Q4 old_server_id => ABORT" \
  1 "before.server_id" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-wrong-oldsid.json" "$SYN_VOL_ID"

# Strict JSON & set -e safety on Phase F.
write_syn_json "$TMP/q4-exit-dup.json" '{"provider_status":"running","provider_status":"off"}'
check_optin "Phase F: duplicate keys in Q4-exit JSON refused => ABORT" \
  1 "duplicate-key" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-dup.json" "$SYN_VOL_ID"

write_syn_json "$TMP/q4-exit-nan.json" '{"active_writers":NaN}'
check_optin "Phase F: NaN in Q4-exit JSON refused => ABORT" \
  1 "nonfinite-number" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-nan.json" "$SYN_VOL_ID"

check_optin_sete "Phase F: malformed Q4-exit JSON under set -euo pipefail emits clean ABORT rc=1" \
  1 "ABORT" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/garbage.json" "$SYN_VOL_ID"

# Phase F plan refusals (including multi-doc, duplicate keys, NaN, and deposed/moved/importing markers).
mk_phase_f_plan "$TMP/phase-f-forget.json" '["forget"]' "$SYN_VOL_ID"
check_optin "Phase F: forget action refused => ABORT" \
  1 "forget" web1_replace_gate_phase_f "$TMP/phase-f-forget.json" "$TMP/q4-exit-ok.json" "$SYN_VOL_ID"

mk_phase_f_plan "$TMP/phase-f-dc.json" '["delete","create"]' "$SYN_VOL_ID"
check_optin "Phase F: delete+create on attachment refused => ABORT" \
  1 "delete" web1_replace_gate_phase_f "$TMP/phase-f-dc.json" "$TMP/q4-exit-ok.json" "$SYN_VOL_ID"

mk_phase_f_plan "$TMP/phase-f-wrong-vol.json" '["delete"]' "$SYN_OTHER_VOL_ID"
check_optin "Phase F: wrong before.volume_id refused => ABORT" \
  1 "volume_id" web1_replace_gate_phase_f "$TMP/phase-f-wrong-vol.json" "$TMP/q4-exit-ok.json" "$SYN_VOL_ID"

cat "$TMP/phase-f-ok.json" "$TMP/phase-f-ok.json" > "$TMP/phase-f-multidoc.json"
check_optin "Phase F: multi-document JSON stream refused => ABORT" \
  1 "multi_doc" web1_replace_gate_phase_f "$TMP/phase-f-multidoc.json" "$TMP/q4-exit-ok.json" "$SYN_VOL_ID"

write_syn_json "$TMP/phase-f-dup.json" '{"resource_changes":[],"resource_changes":[]}'
check_optin "Phase F: duplicate keys in plan JSON refused => ABORT" \
  1 "duplicate_key" web1_replace_gate_phase_f "$TMP/phase-f-dup.json" "$TMP/q4-exit-ok.json" "$SYN_VOL_ID"

for _mk in \
  'deposed|.resource_changes[0].deposed = "abc12345"' \
  'previous_address|.resource_changes[0].previous_address = "hcloud_volume_attachment.old"' \
  'importing|.resource_changes[0].change.importing = {"id":"123"}'; do
  IFS='|' read -r _mlabel _mpatch <<<"$_mk"
  jq -c "$_mpatch" "$TMP/phase-f-ok.json" > "$TMP/phase-f-marker-${_mlabel}.json"
  check_optin "Phase F: forbidden ${_mlabel} plan marker refused => ABORT" \
    1 "forbidden plan marker" web1_replace_gate_phase_f "$TMP/phase-f-marker-${_mlabel}.json" "$TMP/q4-exit-ok.json" "$SYN_VOL_ID"
done

for _f_extra in \
  "server|hcloud_server.web[\"${W1_SYN}\"]|hcloud_server|[\"delete\",\"create\"]" \
  "nic|hcloud_server_network.web[\"${W1_SYN}\"]|hcloud_server_network|[\"delete\"]" \
  "volume|hcloud_volume.workspaces_luks|hcloud_volume|[\"delete\"]" \
  "passphrase|random_password.workspaces_luks|random_password|[\"update\"]" \
  "dns|cloudflare_record.app|cloudflare_record|[\"update\"]" \
  "lb|cloudflare_load_balancer_pool.web_1[0]|cloudflare_load_balancer_pool|[\"update\"]" \
  "tunnel|cloudflare_zero_trust_tunnel_cloudflared_config.web|cloudflare_zero_trust_tunnel_cloudflared_config|[\"update\"]" \
  "web2|hcloud_server.web[\"${W2_SYN}\"]|hcloud_server|[\"update\"]"; do
  IFS='|' read -r _flabel _faddr _ftype _facts <<<"$_f_extra"
  mk_phase_f_plan "$TMP/phase-f-extra-${_flabel}.json" '["delete"]' "$SYN_VOL_ID" \
    "$(jq -cn --arg a "$_faddr" --arg t "$_ftype" --argjson acts "$_facts" '[{address:$a,type:$t,change:{actions:$acts,before:{},after:{}}}]')"
  check_optin "Phase F: extra ${_flabel} change refused => ABORT" \
    1 "out-of-scope" web1_replace_gate_phase_f "$TMP/phase-f-extra-${_flabel}.json" "$TMP/q4-exit-ok.json" "$SYN_VOL_ID"
done

check_optin "Phase F: unreadable plan fails closed => ABORT" \
  1 "unparseable" web1_replace_gate_phase_f "$TMP/garbage.json" "$TMP/q4-exit-ok.json" "$SYN_VOL_ID"

# ── Phase R: 4-member web-1 replacement ──────────────────────────────────────────
mk_f_unassigned() {
  local f="$1" overrides="${2:-}"
  [[ -n "$overrides" ]] || overrides='{}'
  assert_fixture_dir "$f"
  jq -cn \
    --arg vol "$SYN_VOL_ID" \
    --arg old "$SYN_OLD_SID" \
    --arg fsha "$SYN_F_SHA" \
    --arg q4sha "$SYN_Q4_SHA" \
    --arg t_col "$TS_COL" \
    --arg t_val "$TS_VALID" \
    --argjson ov "$overrides" '
    {
      readback_verified: true,
      volume_unassigned: true,
      attached_server_id: null,
      old_server_off: true,
      volume_delete_protection: true,
      volume_id: ($vol | tonumber),
      old_server_id: ($old | tonumber),
      bundle_id: "f-unassigned-bundle-001",
      bundle_sha256: $fsha,
      q4_bundle_sha256: $q4sha,
      collected_at: $t_col,
      valid_until: $t_val
    } + $ov' > "$f"
}

mk_phase_r_plan() {
  local f="$1" jq_patch="${2:-.}"
  assert_fixture_dir "$f"
  jq -cn \
    --arg w1 "$W1_SYN" \
    --arg old "$SYN_OLD_SID" \
    --arg w2 "$SYN_W2_SID" \
    --arg vol "$SYN_VOL_ID" \
    --arg pg "$SYN_PG_ID" '
    {
      format_version: "1.2",
      resource_changes: [
        {
          address: ("hcloud_server.web[\"" + $w1 + "\"]"),
          type: "hcloud_server",
          change: {
            actions: ["delete", "create"],
            before: { id: ($old | tonumber), placement_group_id: ($pg | tonumber), keep_disk: true, shutdown_before_deletion: false },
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
            actions: ["delete", "create"],
            before: { ip: "10.0.1.12", network_id: 1 },
            after: { ip: "10.0.1.12", network_id: 1 },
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
            before: { server_ids: [($old | tonumber), ($w2 | tonumber)] },
            after: { server_ids: [null, ($w2 | tonumber)] },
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

mk_f_unassigned "$TMP/f-unassigned-ok.json"
mk_phase_r_plan "$TMP/phase-r-ok.json"
check_optin "Phase R: happy 4-member replacement plan => PASS" \
  0 "PASS" web1_replace_gate_phase_r "$TMP/phase-r-ok.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

check_optin_xtrace "Phase R: xtrace enabled => ABORT rc 78" \
  web1_replace_gate_phase_r "$TMP/phase-r-ok.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

# Must-PASS Terraform 1.10 nested empty after_unknown skeleton + no-op dependencies.
mk_phase_r_plan "$TMP/phase-r-tf110-skeleton.json" '
  .resource_changes[0].change.after_unknown = {
    id: true, ipv4_address: true, labels: {}, public_net: [{}], network: [{}], placement_group_id: {}
  }
  | .resource_changes[1].change.after_unknown = { id: true, server_id: true, alias_ips: [], ip: {} }
  | .resource_changes[2].change.after_unknown = { id: true, server_id: true, automount: {}, volume_id: {} }
  | .resource_changes[3].change.after_unknown = { server_ids: [true, false], label_selectors: [] }
  | .resource_changes += [
      {address: "hcloud_placement_group.web_spread", type: "hcloud_placement_group", change: {actions: ["no-op"], before: {}, after: {}}},
      {address: "hcloud_volume.workspaces_luks", type: "hcloud_volume", change: {actions: ["no-op"], before: {}, after: {}}},
      {address: "hcloud_server.web[\"web-2\"]", type: "hcloud_server", change: {actions: ["no-op"], before: {}, after: {}}}
    ]'
check_optin "Phase R: MUST-PASS Terraform 1.10 nested empty after_unknown skeleton + no-op deps => PASS" \
  0 "PASS" web1_replace_gate_phase_r "$TMP/phase-r-tf110-skeleton.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

# F-unassigned readback refusals (state + freshness + bundle + strict JSON + set -e).
mk_f_unassigned "$TMP/f-readback-fail.json" '{"readback_verified":false}'
check_optin "Phase R: detach-succeeded / readback-failed refused => ABORT" \
  1 "F-unassigned" web1_replace_gate_phase_r "$TMP/phase-r-ok.json" "$TMP/f-readback-fail.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_f_unassigned "$TMP/f-still-attached.json" '{"volume_unassigned":false,"attached_server_id":200000001}'
check_optin "Phase R: volume still assigned refused => ABORT" \
  1 "F-unassigned" web1_replace_gate_phase_r "$TMP/phase-r-ok.json" "$TMP/f-still-attached.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_f_unassigned "$TMP/f-server-on.json" '{"old_server_off":false}'
check_optin "Phase R: old_server_off=false refused => ABORT" \
  1 "F-unassigned" web1_replace_gate_phase_r "$TMP/phase-r-ok.json" "$TMP/f-server-on.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_f_unassigned "$TMP/f-unprotected.json" '{"volume_delete_protection":false}'
check_optin "Phase R: volume_delete_protection=false refused => ABORT" \
  1 "F-unassigned" web1_replace_gate_phase_r "$TMP/phase-r-ok.json" "$TMP/f-unprotected.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_f_unassigned "$TMP/f-expired.json" "{\"collected_at\":\"${TS_OLD}\",\"valid_until\":\"${TS_EXPIRED}\"}"
check_optin "Phase R: expired F-unassigned evidence refused => ABORT" \
  1 "evidence-expired" web1_replace_gate_phase_r "$TMP/phase-r-ok.json" "$TMP/f-expired.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_f_unassigned "$TMP/f-future.json" "{\"collected_at\":\"${TS_FUTURE}\"}"
check_optin "Phase R: future collected_at in F-unassigned refused => ABORT" \
  1 "collected-at-in-future" web1_replace_gate_phase_r "$TMP/phase-r-ok.json" "$TMP/f-future.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_f_unassigned "$TMP/f-ttl25h.json" "{\"valid_until\":\"${TS_TTL25H}\"}"
check_optin "Phase R: F-unassigned TTL > 24h refused => ABORT" \
  1 "ttl-exceeds-24h" web1_replace_gate_phase_r "$TMP/phase-r-ok.json" "$TMP/f-ttl25h.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_f_unassigned "$TMP/f-bad-sha.json" '{"bundle_sha256":"not-hex"}'
check_optin "Phase R: invalid bundle_sha256 in F-unassigned refused => ABORT" \
  1 "invalid-bundle-sha256" web1_replace_gate_phase_r "$TMP/phase-r-ok.json" "$TMP/f-bad-sha.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_f_unassigned "$TMP/f-empty-bid.json" '{"bundle_id":""}'
check_optin "Phase R: empty bundle_id in F-unassigned refused => ABORT" \
  1 "invalid-bundle-id" web1_replace_gate_phase_r "$TMP/phase-r-ok.json" "$TMP/f-empty-bid.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

check_optin_sete "Phase R: malformed F-unassigned JSON under set -euo pipefail emits clean ABORT rc=1" \
  1 "ABORT" web1_replace_gate_phase_r "$TMP/phase-r-ok.json" "$TMP/garbage.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

# Phase R member & attribute refusals (including SEC-01/PAT-1/CQA-05/DIG-04/UI-05/SEC-04).
mk_phase_r_plan "$TMP/phase-r-wrong-old-id.json" ".resource_changes[0].change.before.id = ${SYN_NEW_SID}"
check_optin "Phase R: wrong before.id on server => ABORT" \
  1 "before.id" web1_replace_gate_phase_r "$TMP/phase-r-wrong-old-id.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-shutdown.json" '.resource_changes[0].change.after.shutdown_before_deletion = true'
check_optin "Phase R: shutdown_before_deletion=true refused => ABORT" \
  1 "shutdown_before_deletion" web1_replace_gate_phase_r "$TMP/phase-r-shutdown.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-shutdown-str.json" '.resource_changes[0].change.after.shutdown_before_deletion = "true"'
check_optin "Phase R: string shutdown_before_deletion=\"true\" refused (CQA-05) => ABORT" \
  1 "shutdown_before_deletion" web1_replace_gate_phase_r "$TMP/phase-r-shutdown-str.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-shutdown-num.json" '.resource_changes[0].change.after.shutdown_before_deletion = 1'
check_optin "Phase R: numeric shutdown_before_deletion=1 refused (CQA-05) => ABORT" \
  1 "shutdown_before_deletion" web1_replace_gate_phase_r "$TMP/phase-r-shutdown-num.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-before-shutdown.json" '.resource_changes[0].change.before.shutdown_before_deletion = true'
check_optin "Phase R: before.shutdown_before_deletion=true refused (DIG-04) => ABORT" \
  1 "shutdown_before_deletion" web1_replace_gate_phase_r "$TMP/phase-r-before-shutdown.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-after-unk-true.json" '.resource_changes[0].change.after_unknown = true'
check_optin "Phase R: non-object truthy after_unknown=true fails closed (SEC-01/PAT-1) => ABORT" \
  1 "shutdown_before_deletion" web1_replace_gate_phase_r "$TMP/phase-r-after-unk-true.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-after-unk-null.json" '.resource_changes[0].change.after_unknown = null'
check_optin "Phase R: null after_unknown fails closed (SEC-01) => ABORT" \
  1 "shutdown_before_deletion" web1_replace_gate_phase_r "$TMP/phase-r-after-unk-null.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_f_unassigned "$TMP/f-unassigned-no-q4sha.json" '{"q4_bundle_sha256":null}'
check_optin "Phase R: missing q4_bundle_sha256 on F unassigned evidence refused (DIG-07-R) => ABORT" \
  1 "q4-bundle-reused" web1_replace_gate_phase_r "$TMP/phase-r-ok.json" "$TMP/f-unassigned-no-q4sha.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_q4_exit "$TMP/q4-exit-offhost-verify.json" '{"stage":"q4_offhost_verify"}'
check_optin "Phase F: stage=q4_offhost_verify accepted for cross-gate compatibility (DIG-03-R) => PASS" \
  0 "PASS" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-offhost-verify.json" "$SYN_VOL_ID"

mk_q4_exit "$TMP/q4-exit-pre-quiesce.json" '{"stage":"pre_quiesce_verify"}'
check_optin "Phase F: stage=pre_quiesce_verify refused (DIG-03-R) => ABORT" \
  1 "b2-only-or-wrong-stage" web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-pre-quiesce.json" "$SYN_VOL_ID"

mk_phase_r_plan "$TMP/phase-r-missing-srv-cfg.json" '.configuration.root_module.resources = [.configuration.root_module.resources[1]]'
check_optin "Phase R: missing hcloud_server.web config block fails closed (DIG-04) => ABORT" \
  1 "configuration block missing" web1_replace_gate_phase_r "$TMP/phase-r-missing-srv-cfg.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-deposed.json" '.resource_changes[0].deposed = "deadbeef"'
check_optin "Phase R: deposed plan marker refused (UI-05/SEC-06) => ABORT" \
  1 "forbidden plan marker" web1_replace_gate_phase_r "$TMP/phase-r-deposed.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-importing.json" '.resource_changes[1].change.importing = {"id":"1"}'
check_optin "Phase R: importing plan marker refused (UI-05/SEC-06) => ABORT" \
  1 "forbidden plan marker" web1_replace_gate_phase_r "$TMP/phase-r-importing.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-keepdisk.json" '.resource_changes[0].change.after.keep_disk = false'
check_optin "Phase R: keep_disk=false refused => ABORT" \
  1 "keep_disk" web1_replace_gate_phase_r "$TMP/phase-r-keepdisk.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-no-pg.json" 'del(.resource_changes[0].change.after.placement_group_id)'
check_optin "Phase R: missing create-time placement_group_id refused => ABORT" \
  1 "placement_group_id" web1_replace_gate_phase_r "$TMP/phase-r-no-pg.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-wrong-pg.json" ".resource_changes[0].change.after.placement_group_id = ${SYN_OTHER_PG_ID}"
check_optin "Phase R: wrong create-time placement_group_id refused => ABORT" \
  1 "placement_group_id" web1_replace_gate_phase_r "$TMP/phase-r-wrong-pg.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-ignore-pg.json" '.configuration.root_module.resources[0].lifecycle.ignore_changes = ["placement_group_id"]'
check_optin "Phase R: ignore_changes on placement_group_id refused => ABORT" \
  1 "ignore_changes" web1_replace_gate_phase_r "$TMP/phase-r-ignore-pg.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-cbd-order.json" '.resource_changes[0].change.actions = ["create","delete"]'
check_optin "Phase R: create_before_destroy action order [create,delete] refused => ABORT" \
  1 "create_before_destroy" web1_replace_gate_phase_r "$TMP/phase-r-cbd-order.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-cbd-cfg.json" '.configuration.root_module.resources[0].lifecycle.create_before_destroy = true'
check_optin "Phase R: config lifecycle.create_before_destroy=true refused => ABORT" \
  1 "create_before_destroy" web1_replace_gate_phase_r "$TMP/phase-r-cbd-cfg.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-nic-ip.json" '.resource_changes[1].change.after.ip = "10.0.1.19"'
check_optin "Phase R: NIC IP drift refused => ABORT" \
  1 "NIC" web1_replace_gate_phase_r "$TMP/phase-r-nic-ip.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-att-dc.json" '.resource_changes[2].change.actions = ["delete","create"]'
check_optin "Phase R: LUKS attachment [delete,create] refused (must be create-only) => ABORT" \
  1 "create-only" web1_replace_gate_phase_r "$TMP/phase-r-att-dc.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-att-automount.json" '.resource_changes[2].change.after.automount = true'
check_optin "Phase R: LUKS attachment automount=true refused => ABORT" \
  1 "automount" web1_replace_gate_phase_r "$TMP/phase-r-att-automount.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-att-literal-sid.json" '.resource_changes[2].change.after.server_id = 200000003 | .resource_changes[2].change.after_unknown.server_id = false'
check_optin "Phase R: LUKS attachment hardcoded server_id (not after_unknown) refused => ABORT" \
  1 "server_id" web1_replace_gate_phase_r "$TMP/phase-r-att-literal-sid.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-att-bad-ref.json" '.configuration.root_module.resources[1].expressions.server_id = {constant_value: 200000003}'
check_optin "Phase R: LUKS attachment literal constant_value server_id config ref refused => ABORT" \
  1 "config ref" web1_replace_gate_phase_r "$TMP/phase-r-att-bad-ref.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-att-no-pd.json" '.configuration.root_module.resources[1].lifecycle.prevent_destroy = false'
check_optin "Phase R: LUKS attachment prevent_destroy=false refused => ABORT" \
  1 "prevent_destroy" web1_replace_gate_phase_r "$TMP/phase-r-att-no-pd.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mk_phase_r_plan "$TMP/phase-r-fw-drops-w2.json" '.resource_changes[3].change.after.server_ids = [null]'
check_optin "Phase R: firewall update dropping expected web-2 server_id refused => ABORT" \
  1 "firewall" web1_replace_gate_phase_r "$TMP/phase-r-fw-drops-w2.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

for _r_extra in \
  "pg|hcloud_placement_group.web_spread|hcloud_placement_group|[\"update\"]" \
  "luks_vol|hcloud_volume.workspaces_luks|hcloud_volume|[\"update\"]" \
  "passphrase|doppler_secret.workspaces_luks_key|doppler_secret|[\"update\"]" \
  "web2|hcloud_server.web[\"${W2_SYN}\"]|hcloud_server|[\"update\"]" \
  "dns|cloudflare_record.app|cloudflare_record|[\"update\"]" \
  "lb|cloudflare_load_balancer_pool.web_1[0]|cloudflare_load_balancer_pool|[\"update\"]" \
  "tunnel|cloudflare_zero_trust_tunnel_cloudflared_config.web|cloudflare_zero_trust_tunnel_cloudflared_config|[\"update\"]" \
  "betterstack|betteruptime_heartbeat.web_nic_guard[\"${W2_SYN}\"]|betteruptime_heartbeat|[\"update\"]" \
  "provisioner|terraform_data.web1_ssh_provisioner|terraform_data|[\"create\"]"; do
  IFS='|' read -r _rlabel _raddr _rtype _racts <<<"$_r_extra"
  mk_phase_r_plan "$TMP/phase-r-extra-${_rlabel}.json" \
    ".resource_changes += [{\"address\":\"${_raddr//\"/\\\"}\",\"type\":\"${_rtype}\",\"change\":{\"actions\":${_racts},\"before\":{},\"after\":{}}}]"
  check_optin "Phase R: extra ${_rlabel} positive action refused => ABORT" \
    1 "out-of-scope" web1_replace_gate_phase_r "$TMP/phase-r-extra-${_rlabel}.json" "$TMP/f-unassigned-ok.json" \
    "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"
done

# ── 21-phase recovery classifier ─────────────────────────────────────────────────
mk_recovery_input() {
  local f="$1" phase="$2" fclass="$3" overrides="${4:-}"
  [[ -n "$overrides" ]] || overrides='{}'
  assert_fixture_dir "$f"
  jq -cn --arg ph "$phase" --arg fc "$fclass" --argjson ov "$overrides" '
    {
      phase: $ph,
      command_index: 1,
      command_failed: true,
      dispatch_continued: false,
      always_readonly_boundary: true,
      always_mutated: false,
      last_success_marker: "Q4_VERIFIED",
      failure_class: $fc,
      fresh_live_state: {
        source: "live_api",
        inventory_complete: true,
        epoch_correlated: true,
        web1_server_present: false,
        volume_attachment_state: "unassigned",
        volume_delete_protection: true,
        mounts_active: 0,
        active_writers: 0,
        readback_verified: true
      }
    } * $ov' > "$f"
}

# Actionable classified recovery arms exit 0 (VERDICT=CLASSIFIED); explicit HOLD arms exit 1 (VERDICT=HOLD).
for _row in \
  '0|CLASSIFIED|R|absent|route=absent_create_recovery|{}' \
  '0|CLASSIFIED|R|tainted|route=tainted_replace_or_hold|{"fresh_live_state":{"web1_server_present":true}}' \
  '1|HOLD|F|f_detach_readback_failed|route=HOLD_READBACK_REQUIRED|{"fresh_live_state":{"readback_verified":false}}' \
  '0|CLASSIFIED|R|r_partial_failure|route=reconcile_live_state_before_retry|{}' \
  '1|HOLD|VERIFY|create_succeeded_verify_failed|route=HOLD_KEEP_WEB2_SERVING_DIAGNOSE_NEW_WEB1|{"fresh_live_state":{"web1_server_present":true}}' \
  '1|HOLD|R|attach_unknown_state|route=HOLD_VOLUME_STATE_UNKNOWN|{"fresh_live_state":{"volume_attachment_state":"unknown"}}' \
  '0|CLASSIFIED|MGMT_SSH|partial_mgmt_failover|route=reconcile_mgmt_routes_before_q|{}' \
  '1|HOLD|DEPLOY_FAILBACK|deploy_failback_failed|route=HOLD_KEEP_WEB2_DEPLOY_ROUTE|{}' \
  '1|HOLD|FINAL_RELEASE|final_release_failed|route=HOLD_FREEZE_ACTIVE_KEEP_B4|{}' \
  '1|HOLD|POST_RELEASE_VERIFY|b5_failed|route=HOLD_KEEP_FROZEN_DO_NOT_UNPAUSE|{}' \
  '1|HOLD|UNPAUSE|partial_or_uncertain_unpause|route=HOLD_REVERIFY_FREEZE_STATE|{}' \
  '1|HOLD|LISTENER_HANDOFF|duplicate_or_crash_or_timeout_or_lost_runner_or_stale_approval|route=HOLD_RECONCILE_FRESH_ATTEMPT_1|{}'; do
  IFS='|' read -r _rrc _rverd _rph _rfc _rroute _rov <<<"$_row"
  mk_recovery_input "$TMP/rec-${_rfc}.json" "$_rph" "$_rfc" "$_rov"
  check_optin "recovery classify row ${_rfc} (phase ${_rph}) => VERDICT=${_rverd} rc=${_rrc} + dispatch_terminated=true" \
    "$_rrc" "VERDICT=${_rverd} phase=${_rph} command_index=1 class=${_rfc} ${_rroute} dispatch_terminated=true" \
    web1_recovery_classify "$TMP/rec-${_rfc}.json"
done

check_optin_xtrace "recovery classify: xtrace enabled => HOLD_UNKNOWN rc 78" \
  web1_recovery_classify "$TMP/rec-absent.json"

# Global volume_attachment_state == "unknown" MUST force HOLD_UNKNOWN (rc 1) even on tainted/r_partial_failure (DIG-05).
mk_recovery_input "$TMP/rec-tainted-vol-unk.json" "R" "tainted" \
  '{"fresh_live_state":{"web1_server_present":true,"volume_attachment_state":"unknown"}}'
check_optin "recovery classify: volume_attachment_state=unknown overrides tainted => HOLD_UNKNOWN rc 1 (DIG-05)" \
  1 "VERDICT=HOLD_UNKNOWN reason=volume_attachment_state_unknown" web1_recovery_classify "$TMP/rec-tainted-vol-unk.json"

mk_recovery_input "$TMP/rec-rpartial-vol-unk.json" "R" "r_partial_failure" \
  '{"fresh_live_state":{"volume_attachment_state":"unknown"}}'
check_optin "recovery classify: volume_attachment_state=unknown overrides r_partial_failure => HOLD_UNKNOWN rc 1 (DIG-05)" \
  1 "VERDICT=HOLD_UNKNOWN reason=volume_attachment_state_unknown" web1_recovery_classify "$TMP/rec-rpartial-vol-unk.json"

mk_recovery_input "$TMP/rec-absent-phase-f.json" "F" "absent" '{}'
check_optin "recovery classify: absent claimed in Phase F => HOLD_UNKNOWN rc 1 (DIG-05)" \
  1 "phase_incompatible_with_absent" web1_recovery_classify "$TMP/rec-absent-phase-f.json"

# Duplicate-key & non-finite & multi-doc strict JSON checks on recovery classifier (AN-5 / SEC-04).
write_syn_json "$TMP/rec-dup-key.json" \
  '{"phase":"R","command_index":1,"command_failed":true,"always_readonly_boundary":true,"always_mutated":true,"always_mutated":false,"last_success_marker":"Q4","failure_class":"absent","fresh_live_state":{"source":"live_api","inventory_complete":true,"epoch_correlated":true,"web1_server_present":false,"volume_attachment_state":"unassigned","volume_delete_protection":true,"mounts_active":0,"active_writers":0,"readback_verified":true}}'
check_optin "recovery classify: duplicate JSON keys refused => HOLD_UNKNOWN (AN-5/SEC-04)" \
  1 "reason=duplicate_key" web1_recovery_classify "$TMP/rec-dup-key.json"

# Verify every single one of the 21 canonical phases is admitted by the enum (OK rc=0 + HOLD rc=1).
_all_21_ok=1
for _ph21 in \
  MGMT_SSH MGMT_DEPLOY MGMT_FALLBACK HOSTKEY_PREP \
  Q1 Q2 Q3 Q4 F R IDENTITY_ATTEST HOSTKEY_CAPTURE VERIFY \
  LB_REPOINT APEX_UPDATE RESTORE DEPLOY_FAILBACK FINAL_RELEASE \
  POST_RELEASE_VERIFY UNPAUSE LISTENER_HANDOFF; do
  mk_recovery_input "$TMP/rec-ph21-ok.json" "$_ph21" "none" '{"command_failed":false}'
  if ! web1_recovery_classify "$TMP/rec-ph21-ok.json" >/dev/null 2>&1; then
    _all_21_ok=0
    break
  fi
  mk_recovery_input "$TMP/rec-ph21-hold.json" "$_ph21" "duplicate_or_crash_or_timeout_or_lost_runner_or_stale_approval" '{}'
  _ph_out="$(web1_recovery_classify "$TMP/rec-ph21-hold.json" 2>&1)"; _ph_rc=$?
  if [[ "$_ph_rc" -ne 1 || "$_ph_out" != *"VERDICT=HOLD phase=${_ph21} "* ]]; then
    _all_21_ok=0
    break
  fi
done
cases=$((cases + 1))
if [[ "$_all_21_ok" -eq 1 ]]; then
  pass "recovery classify accepts all 21 canonical phases (MGMT_SSH..LISTENER_HANDOFF) for OK rc=0 and HOLD rc=1"
else
  fail "recovery classify rejected a canonical phase (${_ph21})" "1" ""
fi

# Unknown / contradictory / boundary-violating inputs => HOLD_UNKNOWN rc 1.
mk_recovery_input "$TMP/rec-unknown-phase.json" "BOGUS_PHASE" "duplicate_or_crash_or_timeout_or_lost_runner_or_stale_approval" '{}'
check_optin "recovery classify: unknown phase => HOLD_UNKNOWN" \
  1 "HOLD_UNKNOWN" web1_recovery_classify "$TMP/rec-unknown-phase.json"

mk_recovery_input "$TMP/rec-unknown-class.json" "R" "bogus_class" '{}'
check_optin "recovery classify: unknown failure class => HOLD_UNKNOWN" \
  1 "HOLD_UNKNOWN" web1_recovery_classify "$TMP/rec-unknown-class.json"

mk_recovery_input "$TMP/rec-contradict-absent.json" "R" "absent" '{"fresh_live_state":{"web1_server_present":true}}'
check_optin "recovery classify: absent claimed while web-1 server live => HOLD_UNKNOWN" \
  1 "HOLD_UNKNOWN" web1_recovery_classify "$TMP/rec-contradict-absent.json"

mk_recovery_input "$TMP/rec-contradict-vol.json" "R" "absent" '{"fresh_live_state":{"volume_attachment_state":"unknown"}}'
check_optin "recovery classify: absent claimed while volume attachment unknown => HOLD_UNKNOWN" \
  1 "HOLD_UNKNOWN" web1_recovery_classify "$TMP/rec-contradict-vol.json"

mk_recovery_input "$TMP/rec-config-only.json" "R" "absent" '{"fresh_live_state":{"source":"configuration_only"}}'
check_optin "recovery classify: configuration_only inventory refused => HOLD_UNKNOWN" \
  1 "HOLD_UNKNOWN" web1_recovery_classify "$TMP/rec-config-only.json"

mk_recovery_input "$TMP/rec-always-write.json" "R" "absent" '{"always_readonly_boundary":false}'
check_optin "recovery classify: always() non-readonly boundary refused => HOLD_UNKNOWN" \
  1 "HOLD_UNKNOWN" web1_recovery_classify "$TMP/rec-always-write.json"

mk_recovery_input "$TMP/rec-not-terminated.json" "R" "absent" '{"dispatch_continued":true}'
check_optin "recovery classify: failed command without dispatch termination refused => HOLD_UNKNOWN" \
  1 "HOLD_UNKNOWN" web1_recovery_classify "$TMP/rec-not-terminated.json"

# ── Scratch-copy cmp -s mutation controls for the 3 new opt-in functions ─────────
mk_q4_exit "$TMP/q4-exit-b2flag.json" '{"b2_only":true}'
mutate_optin_sole "Phase F Q4-exit B2-only guard" \
  's/if q4.get("b2_only") is True or q4.get("boundary") == "B2":/if False:/' \
  web1_replace_gate_phase_f "$TMP/phase-f-ok.json" "$TMP/q4-exit-b2flag.json" "$SYN_VOL_ID"

mutate_optin_sole "Phase F volume_id match guard" \
  's/if \[\[ "\$f_attach_vol_ok" -ne 1 \]\]; then/if false; then/' \
  web1_replace_gate_phase_f "$TMP/phase-f-wrong-vol.json" "$TMP/q4-exit-ok.json" "$SYN_VOL_ID"

mutate_optin_sole "Phase F out-of-scope guard" \
  's/if \[\[ "\$f_oos" -ne 0 \]\]; then/if false; then/' \
  web1_replace_gate_phase_f "$TMP/phase-f-extra-dns.json" "$TMP/q4-exit-ok.json" "$SYN_VOL_ID"

mutate_optin_sole "Phase F plan marker guard" \
  's/if val is not None and val is not False:/if False:/' \
  web1_replace_gate_phase_f "$TMP/phase-f-marker-deposed.json" "$TMP/q4-exit-ok.json" "$SYN_VOL_ID"

mutate_optin_sole "Phase R F-unassigned readback guard" \
  's/if \[\[ "\$f_verdict" != "ok" \]\]; then/if false; then/' \
  web1_replace_gate_phase_r "$TMP/phase-r-ok.json" "$TMP/f-readback-fail.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mutate_optin_sole "Phase R missing hcloud_server.web config block guard" \
  's/if \[\[ "\$r_srv_cfg_present" -lt 1 \]\]; then/if false; then/' \
  web1_replace_gate_phase_r "$TMP/phase-r-missing-srv-cfg.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mutate_optin_sole "Phase R shutdown_before_deletion guard" \
  's/if \[\[ "\$r_srv_shutdown_ok" -ne 1 \]\]; then/if false; then/' \
  web1_replace_gate_phase_r "$TMP/phase-r-shutdown-str.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mutate_optin_sole "Phase R automount=false guard" \
  's/if \[\[ "\$r_att_automount_ok" -ne 1 \]\]; then/if false; then/' \
  web1_replace_gate_phase_r "$TMP/phase-r-att-automount.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mutate_optin_sole "Phase R create-time placement_group_id guard" \
  's/if \[\[ "\$r_srv_pg_ok" -ne 1 \]\]; then/if false; then/' \
  web1_replace_gate_phase_r "$TMP/phase-r-no-pg.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mutate_optin_sole "Phase R attachment create-only guard" \
  's/if \[\[ "\$r_att_create_only" -ne 1 \]\]; then/if false; then/' \
  web1_replace_gate_phase_r "$TMP/phase-r-att-dc.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mutate_optin_sole "Phase R out-of-scope guard" \
  's/if \[\[ "\$r_oos" -ne 0 \]\]; then/if false; then/' \
  web1_replace_gate_phase_r "$TMP/phase-r-extra-dns.json" "$TMP/f-unassigned-ok.json" \
  "$SYN_OLD_SID" "$SYN_W2_SID" "$SYN_VOL_ID" "$SYN_PG_ID"

mutate_optin_sole "recovery classify always-readonly guard" \
  's/if doc.get("always_readonly_boundary") is not True or doc.get("always_mutated") is True:/if False:/' \
  web1_recovery_classify "$TMP/rec-always-write.json"

mutate_optin_sole "recovery classify global volume_attachment_state=unknown guard" \
  's/if st.get("volume_attachment_state") == "unknown":/if False:/' \
  web1_recovery_classify "$TMP/rec-tainted-vol-unk.json"

mutate_optin_sole "recovery classify absent-contradiction guard" \
  's/st.get("web1_server_present") is not False/False/' \
  web1_recovery_classify "$TMP/rec-contradict-absent.json"

# ── ANTI-VACUITY FLOOR ────────────────────────────────────────────────────────────
#
# `cases` is incremented at every check/mutate call site and NEVER inside pass()/fail(), so it
# moves whether or not a verdict is recorded. Two assertions: the conservation identity (every
# case recorded exactly one verdict — a neutered pass/fail breaks it) and a floor (deleting a
# block of arms lowers `cases` and reddens the floor). A FLOOR, not equality: it is developer
# incremented, and `-eq` trains people to bump it unread.
CASES_FLOOR=250
_verdicts=$((passes + fails))
if [[ "$cases" -ne "$_verdicts" ]]; then
  fails=$((fails + 1))
  printf '  FAIL CONSERVATION: %s cases ran but %s verdicts were recorded (a pass/fail was dropped).\n' "$cases" "$_verdicts"
elif [[ "$cases" -lt "$CASES_FLOOR" ]]; then
  fails=$((fails + 1))
  printf '  FAIL ANTI-VACUITY: only %s cases ran, floor is %s. Arms were deleted or the suite exited early.\n' "$cases" "$CASES_FLOOR"
else
  printf '  ok   anti-vacuity floor: %s cases ran, each recorded one verdict (floor %s)\n' "$cases" "$CASES_FLOOR"
fi

printf '\n=== %d passed, %d failed ===\n\n' "$passes" "$fails"
[[ "$fails" -eq 0 ]]
