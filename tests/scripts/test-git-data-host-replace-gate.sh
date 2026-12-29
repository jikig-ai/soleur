#!/usr/bin/env bash
# Tests for tests/scripts/lib/git-data-host-replace-gate.sh (sourced by the
# git_data_host_replace job in .github/workflows/apply-web-platform-infra.yml, #6242).
#
# The gate reads a `terraform show -json <plan>` document and PASSes (rc=0) iff the plan
# is EXACTLY the scoped git-data-host recreate: hcloud_server.git_data + its dependents
# (server_network + the LUKS volume_attachment replaced, firewall_attachment update-in-place),
# with the LUKS data volume (hcloud_volume.git_data_luks) and the LUKS passphrase
# (random_password.git_data_luks + doppler_secret.git_data_luks_key) PRESERVED BY OMISSION (not
# in the -target set, so any positive action on them is out_of_scope), the new host positively
# re-attached to its private NIC + the LUKS store + deny-all firewall, and no out-of-scope
# change. The retired plaintext pair (hcloud_volume.git_data, hcloud_volume_attachment.git_data)
# is in no allow-set: the RETIRED_ADDRS rows below prove a create, update, delete or forget on
# either is refused (a `no-op` or `read` is not a change), in replace and in rotate. Do NOT simplify the gate to the registry or inngest shape.
#
# Non-vacuity discipline (RED-verification for a gating primitive): each FAIL fixture
# differs from the PASS fixture by ONE mutation of the exact class the gate must catch,
# so a gate that ignored that class would wrongly pass. Deterministic; no network.
# All fixtures are SYNTHESIZED (cq-test-fixtures-synthesized-only) — modeled on the scoped
# -replace plan shape (server/network/LUKS-attachment=delete+create,
# firewall_attachment=update, volumes/passphrase=no-op/absent). No captured real plan file.
#
# This suite also covers the POST-apply backstop git_data_host_post_apply_assert (#10137): rows PA1-PA8
# grade the saved plan per mode (replace: the LUKS volume preserved; rotate: no volume assertion), and
# PM2-PM7 neuter each of its arms on a copy of the lib (see the section before the anti-vacuity floor).
#
# Run: bash tests/scripts/test-git-data-host-replace-gate.sh

set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/scripts/lib/git-data-host-replace-gate.sh
source "${DIR}/lib/git-data-host-replace-gate.sh"

passes=0
fails=0
pass() { passes=$((passes + 1)); }
fail() { fails=$((fails + 1)); echo "FAIL: $1" >&2; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# ── #8189 root-key arm fixtures ───────────────────────────────────────────────────
# The gate now ends in git_data_root_key_arm (tests/scripts/lib/git-data-root-key-arm-gate.sh),
# so every PASS fixture carries what that arm reads: data.hcloud_ssh_keys.git_data_root
# resolved in prior_state, hcloud_ssh_key.default in prior_state, both ids on the recreated
# server, and a committed-anchor fingerprint file. root_key_fixtures and root_key_prior_state
# live ONCE in the shared harness (sourced here, ahead of its preamble arms below, for them);
# the keys are synthesized into $TMP and deleted on exit — never committed.
# shellcheck source=tests/scripts/lib/gate-suite-harness.sh
source "${DIR}/lib/gate-suite-harness.sh"
root_key_fixtures "${DIR}/lib/git-data-root-key-arm-gate.sh"
PRIOR_STATE="$(root_key_prior_state)"

# A resource_change object with the given address + actions array.
rc_obj() { printf '{"address":"%s","change":{"actions":[%s]}}' "$1" "$2"; }

# The scoped git-data recreate: server + server_network + the LUKS volume_attachment REPLACE
# (delete+create); firewall_attachment UPDATE-in-place (server_ids re-point). The LUKS data
# volume + the LUKS passphrase are UNTARGETED → they do not appear in resource_changes at all
# (preserved by omission). Test 8 exercises the explicit-no-op variant.
# The recreated server carries BOTH key ids as strings (#8189): default "1111" and root 4242.
SERVER_REPLACE='{"address":"hcloud_server.git_data","change":{"actions":["delete","create"],"after":{"ssh_keys":["1111","4242"]},"after_unknown":{"ssh_keys":[false,false]}}}'
NET_REPLACE="$(rc_obj 'hcloud_server_network.git_data' '"delete","create"')"
VA_LUKS_REPLACE="$(rc_obj 'hcloud_volume_attachment.git_data_luks' '"delete","create"')"
FW_UPDATE="$(rc_obj 'hcloud_firewall_attachment.git_data' '"update"')"
# (#7226, ADR-237, Guard 4) The host-key pin rotates WITH the host: the replace job adds
# -replace='tls_private_key.git_data_host_ssh' and -target='doppler_secret.git_data_ssh_host_key',
# so the canonical plan carries a key replace plus a secret update (the value is the new key).
HK_ROTATE="$(rc_obj 'tls_private_key.git_data_host_ssh' '"delete","create"')"
HK_SECRET_UPDATE="$(rc_obj 'doppler_secret.git_data_ssh_host_key' '"update"')"
HK_SET="${HK_ROTATE},${HK_SECRET_UPDATE}"

write_plan() { printf '{"prior_state":%s,"resource_changes":[%s]}' "${2:-$PRIOR_STATE}" "$1" > "$TMP/plan.json"; }

# The canonical PASS fixture (referenced by later single-mutation tests).
PASS_SET="${SERVER_REPLACE},${NET_REPLACE},${VA_LUKS_REPLACE},${FW_UPDATE},${HK_SET}"

# --- Test 1: PASS — exact scoped recreate; the LUKS volume + passphrase preserved by omission ---
write_plan "${PASS_SET}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null; then
  pass
else
  fail "T1: exact scoped git-data recreate (LUKS store + LUKS passphrase omitted) should PASS (rc=0)"
fi

# --- Test 3: FAIL — the LUKS at-rest volume is DELETED (Art.17 store + rollback backstop) ---
LVOL_DELETE="$(rc_obj 'hcloud_volume.git_data_luks' '"delete"')"
write_plan "${PASS_SET},${LVOL_DELETE}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T3: a LUKS volume delete must ABORT (rc=1)"
else
  pass
fi

# --- Test 4: FAIL — the LUKS at-rest volume is REPLACED (delete+create — data lost) ---
LVOL_REPLACE="$(rc_obj 'hcloud_volume.git_data_luks' '"delete","create"')"
write_plan "${PASS_SET},${LVOL_REPLACE}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T4: a LUKS volume replace (delete+create) must ABORT (rc=1)"
else
  pass
fi

# --- Test 5: FAIL — the LUKS passphrase is ROTATED (random_password replace: delete+create) ---
# A rotated passphrase luksOpens a NEW header on fresh boot, stranding the existing at-rest
# data. random_password.git_data_luks is out of the allow-set → out_of_scope AND the named
# luks_passphrase_touched backstop both fire.
LUKS_PW_ROTATE="$(rc_obj 'random_password.git_data_luks' '"delete","create"')"
write_plan "${PASS_SET},${LUKS_PW_ROTATE}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T5: a LUKS passphrase rotation (random_password replace) must ABORT (rc=1)"
else
  pass
fi

# --- Test 6: FAIL — the LUKS key doppler_secret is UPDATED (passphrase-carrier drift) ---
LUKS_SECRET_UPDATE="$(rc_obj 'doppler_secret.git_data_luks_key' '"update"')"
write_plan "${PASS_SET},${LUKS_SECRET_UPDATE}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T6: a LUKS key doppler_secret update (luks_passphrase_touched) must ABORT (rc=1)"
else
  pass
fi

# --- Test 7: FAIL — an out-of-scope resource change (a stray web host update) ---
WEB_UPDATE="$(rc_obj 'hcloud_server.web[\"web-1\"]' '"update"')"
write_plan "${PASS_SET},${WEB_UPDATE}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T7: an out-of-scope change must ABORT (rc=1)"
else
  pass
fi

# --- Test 7b: FAIL — an undelivered in-place update of the LUKS volume (#14762) is out of scope, and the refusal says why ---
LVOL_UPDATE="$(rc_obj 'hcloud_volume.git_data_luks' '"update"')"
write_plan "${PASS_SET},${LVOL_UPDATE}"
T7B_RC=0; T7B_OUT="$(git_data_host_replace_gate "$TMP/plan.json")" || T7B_RC=$?
if [[ "$T7B_RC" -eq 1 && "$T7B_OUT" == *"out_of_scope=1 "* && "$T7B_OUT" == *"HINT"*"hcloud_volume.git_data_luks"* ]]; then
  pass
else
  fail "T7b: a pending LUKS volume update must ABORT with out_of_scope=1 and the HINT (rc=${T7B_RC})"
fi

# --- Test 8 (control: no-op/read on a retired address passes by design): PASS — the volumes/passphrase
# appear as explicit ["no-op"] (still preserved). A `no-op` (or a `read`) on the retired plaintext
# volume is not a change, so the positive-action out_of_scope filter does not fire; the RETIRED_ADDRS
# rows below pin that the four changing verbs do. ---
# A live scoped plan may list the untargeted resources as no-ops rather than omitting them; the
# positive-action out_of_scope filter must EXCLUDE no-op, so the plan still PASSes.
GVOL_NOOP="$(rc_obj 'hcloud_volume.git_data' '"no-op"')"
LVOL_NOOP="$(rc_obj 'hcloud_volume.git_data_luks' '"no-op"')"
LUKS_PW_NOOP="$(rc_obj 'random_password.git_data_luks' '"no-op"')"
LUKS_SECRET_NOOP="$(rc_obj 'doppler_secret.git_data_luks_key' '"no-op"')"
write_plan "${PASS_SET},${GVOL_NOOP},${LVOL_NOOP},${LUKS_PW_NOOP},${LUKS_SECRET_NOOP}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null; then
  pass
else
  fail "T8: the scoped recreate with volumes/passphrase as explicit no-op should PASS (rc=0)"
fi

# --- Test 9: FAIL — no-op plan (server not actually replaced) ---
SERVER_NOOP="$(rc_obj 'hcloud_server.git_data' '"no-op"')"
write_plan "${SERVER_NOOP}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T9: a no-op plan (server_replaced==0) must ABORT (rc=1)"
else
  pass
fi

# --- Test 10: FAIL — server replaced but private NIC stripped (network only deleted) ---
# hcloud_server_network.git_data shows ONLY delete (no create) → the new host boots with no
# private NIC (10.0.1.20), no transport path for web-host push/pull. nic_recreated==0 must ABORT.
NET_DELETE_ONLY="$(rc_obj 'hcloud_server_network.git_data' '"delete"')"
write_plan "${SERVER_REPLACE},${NET_DELETE_ONLY},${VA_LUKS_REPLACE},${FW_UPDATE},${HK_SET}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T10: a NIC-stripped plan (nic_recreated==0) must ABORT (rc=1)"
else
  pass
fi

# --- Test 12: FAIL — LUKS attachment stripped (delete only, no create) ---
# ISOLATES luks_attachment_recreated==0: the new host boots with /mnt/git-data-luks UNMOUNTED
# (the at-rest store) while the NIC and firewall pass. A store counter with no registry analog.
VA_LUKS_DELETE_ONLY="$(rc_obj 'hcloud_volume_attachment.git_data_luks' '"delete"')"
write_plan "${SERVER_REPLACE},${NET_REPLACE},${VA_LUKS_DELETE_ONLY},${FW_UPDATE},${HK_SET}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T12: a LUKS-store-attachment-stripped plan (luks_attachment_recreated==0) must ABORT (rc=1)"
else
  pass
fi

# --- Test 13: FAIL — deny-all firewall stripped (firewall_attachment = ["delete"]) ---
# ISOLATES firewall_ok==0: the new host is naked on its public IP. Every other clause holds.
FW_DELETE="$(rc_obj 'hcloud_firewall_attachment.git_data' '"delete"')"
write_plan "${SERVER_REPLACE},${NET_REPLACE},${VA_LUKS_REPLACE},${FW_DELETE},${HK_SET}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T13: a firewall-stripped plan (firewall_ok==0) must ABORT (rc=1)"
else
  pass
fi

# --- Test 14: FAIL — server updated in-place, NOT replaced (no fresh cloud-init) ---
# server = ["update"] (no delete+create) so cloud-init never re-runs. ISOLATES
# server_replaced==0 (oos=0 since update is in-allow-set; every other clause holds).
SERVER_UPDATE="$(rc_obj 'hcloud_server.git_data' '"update"')"
write_plan "${SERVER_UPDATE},${NET_REPLACE},${VA_LUKS_REPLACE},${FW_UPDATE},${HK_SET}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T14: an in-place server update (server_replaced==0) must ABORT (rc=1)"
else
  pass
fi

# --- Test 14b: FAIL — server CREATED, not replaced (a birth shape on the replace route) ---
# T14's update-only server is also refused by the root-key arm (no created server), so it cannot see
# the server_replaced clause alone. A created server that carries both key ids passes that arm, which
# leaves server_replaced==0 as the only refusal (#11194 mutation battery, G1-7).
SERVER_CREATE_ONLY='{"address":"hcloud_server.git_data","change":{"actions":["create"],"after":{"ssh_keys":["1111","4242"]},"after_unknown":{"ssh_keys":[false,false]}}}'
write_plan "${SERVER_CREATE_ONLY},${NET_REPLACE},${VA_LUKS_REPLACE},${FW_UPDATE},${HK_SET}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T14b: a create-only server (server_replaced==0, root-key arm satisfied) must ABORT (rc=1)"
else
  pass
fi

# --- Test 15: PASS — a data-source ["read"] AND an out-of-allow-set ["no-op"] ---
# The positive-action out_of_scope filter must EXCLUDE both `read` (data source) and `no-op`
# (a stray in-graph resource): neither is a positive action, so the plan still PASSes.
DATA_READ="$(rc_obj 'data.hcloud_image.git_data_os' '"read"')"
WEB_NOOP="$(rc_obj 'hcloud_server.web[\"web-1\"]' '"no-op"')"
write_plan "${PASS_SET},${DATA_READ},${WEB_NOOP}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null; then
  pass
else
  fail "T15: a plan with a data-source read + an out-of-scope no-op should still PASS (rc=0)"
fi

# --- Tests IP1-IP3 (keyward B-2, #13890, Guard 7): the reserved primary IPv4 ---------------------
# hcloud_primary_ip.git_data_v4 is referenced by the server's public_net, so a -target on the server
# pulls it into the plan as a dependency. It must survive the replace UNCHANGED (keyward pins it): a no-op
# passes; any positive action on it is outside the allow-set and scores out_of_scope; a server UPDATE
# whose only diff is public_net (the IP swapped in place, no fresh cloud-init) stays RED.
IP_NOOP="$(rc_obj 'hcloud_primary_ip.git_data_v4' '"no-op"')"
write_plan "${PASS_SET},${IP_NOOP}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null; then
  pass
else
  fail "IP1: the scoped recreate with the primary IPv4 as an explicit no-op should PASS (rc=0)"
fi
IP_UPDATE="$(rc_obj 'hcloud_primary_ip.git_data_v4' '"update"')"
write_plan "${PASS_SET},${IP_UPDATE}"
ip2_out="$(git_data_host_replace_gate "$TMP/plan.json" 2>&1)"; ip2_rc=$?
if [[ "$ip2_rc" -ne 0 && "$ip2_out" == *"out_of_scope=1 "* ]]; then
  pass
else
  fail "IP2: an update on hcloud_primary_ip.git_data_v4 must ABORT with out_of_scope=1 (rc=${ip2_rc}): ${ip2_out:0:300}"
fi
SERVER_PUBNET_UPDATE='{"address":"hcloud_server.git_data","change":{"actions":["update"],"before":{"public_net":[{"ipv4":111,"ipv4_enabled":true,"ipv6_enabled":true}],"ssh_keys":["1111","4242"]},"after":{"public_net":[{"ipv4":222,"ipv4_enabled":true,"ipv6_enabled":true}],"ssh_keys":["1111","4242"]},"after_unknown":{"ssh_keys":[false,false]}}}'
write_plan "${SERVER_PUBNET_UPDATE},${NET_REPLACE},${VA_LUKS_REPLACE},${FW_UPDATE},${HK_SET},${IP_NOOP}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "IP3: a server update whose diff is public_net (no replace, no fresh cloud-init) must ABORT (rc=1)"
else
  pass
fi

# --- #6977 P13 REGRESSION ARM --------------------------------------------------------
#
# WHY THIS EXISTS. #6977 added `depends_on = [doppler_secret.git_data_luks_key]` to
# hcloud_server.git_data, to stop terraform booting the host before the LUKS key exists.
# That edge has a CROSS-PATH consequence this suite owns: the passphrase pair is now
# UPSTREAM of the server, so it enters THIS job's transitive closure and terraform emits
# it as an explicit `no-op` where previously it was absent from resource_changes entirely.
#
# The plan asserted that a no-op does not trip `luks_passphrase_touched` because that
# counter filters on the four MUTATING verbs. That is a claim about a jq filter, and this
# is the arm that measures it rather than inferring it — if it were wrong, the #6977 merge
# would have silently wedged the git-data REPLACE path (a gate that always fails is an
# outage, not a tripwire) and nothing else in the tree would have noticed.
PASSPHRASE_NOOP="$(rc_obj 'random_password.git_data_luks' '"no-op"')"
LUKS_SECRET_NOOP="$(rc_obj 'doppler_secret.git_data_luks_key' '"no-op"')"

write_plan "${PASS_SET},${PASSPHRASE_NOOP},${LUKS_SECRET_NOOP}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null; then
  pass
else
  fail "P13 regression: an explicit no-op on the LUKS passphrase pair (now upstream of the server via #6977's depends_on) must NOT trip luks_passphrase_touched — the git-data replace path is wedged"
fi

# NON-VACUITY for the arm above: the same pair with a MUTATING verb must still ABORT.
# Without this, the no-op assertion would also pass against a gate whose passphrase
# counter had been deleted outright — which is the failure it exists to detect.
PASSPHRASE_UPDATE="$(rc_obj 'random_password.git_data_luks' '"update"')"
write_plan "${PASS_SET},${PASSPHRASE_UPDATE}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "P13 non-vacuity: an UPDATE on the LUKS passphrase must still ABORT — the counter has been neutered, so the no-op arm above proves nothing"
else
  pass
fi


# ── #6997: the shared fail-closed preamble is INVOKED, not merely sourced ─────────
#
# A1/A2 pin the two degraded shapes the retrofit closes. Both PASSED this gate's
# predecessor: an entry with "actions": [] is invisible to `any(...)` and to
# `index("delete")` simultaneously, and a scalar `.change` makes a negative-search
# classifiability check read a jq ERROR as "condition false".
#
# A4 is the arm that cannot be replaced by anything in test-plan-gate-preamble.sh: it
# proves THIS gate calls the preamble. Neutering the call must leave the plan REJECTED
# (so the retrofit never opened a door) while the preamble-distinctive signature
# DISAPPEARS (so the rejection was really the preamble's).
#
# THE ANCHOR IS NOT THE GATE NAME. Every abort this gate emits — including its own
# pre-existing ones — is prefixed with the gate name, so a name anchor cannot tell a
# preamble abort from a gate abort and the arm would be a redness detector, not a
# binding. `unclassifiable plan entry` is text only the preamble can produce.
_PG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GATE="${_PG_DIR}/lib/git-data-host-replace-gate.sh"
PREAMBLE="${_PG_DIR}/lib/plan-gate-preamble.sh"
# The shared harness was sourced at the top (the root-key fixtures need it first).

# The harness's own wrappers self-test here. gate_check() and gate_mutate_layered() are defined in
# gate-suite-harness.sh, not in this file, so this suite's local instrument self-test never drove
# them: a bare `pass "$name"` in gate_check left six suites totalling 280 assertions green on ONE
# edit. Placed after GATE/PREAMBLE are set, because gate_mutate_layered reads both.
gate_harness_selftest || true

mk_plan "$TMP/pg-d5.json" "[$(rc_empty_actions 'hcloud_volume.workspaces' 'hcloud_volume')]"
mk_plan "$TMP/pg-d6.json" "[$(rc_scalar_change 'hcloud_volume.workspaces' 'hcloud_volume')]"

gate_check "A1 (D5): an EMPTY actions array hiding a destroy => fail-closed ABORT" \
  git_data_host_replace_gate 1 "unclassifiable plan entry" "$TMP/pg-d5.json"
gate_check "A1 (D5): the ABORT is the preamble's and names this gate" \
  git_data_host_replace_gate 1 "git_data_host_replace_gate: ABORT — unclassifiable" "$TMP/pg-d5.json"
gate_check "A2 (D6): a SCALAR .change => fail-closed ABORT" \
  git_data_host_replace_gate 1 "unclassifiable plan entry" "$TMP/pg-d6.json"
gate_check "A2 (D6): the ABORT names the offending address" \
  git_data_host_replace_gate 1 "hcloud_volume.workspaces" "$TMP/pg-d6.json"

gate_mutate_layered "A4: classifiability call (invoked, not merely sourced)" \
  's/^  plan_gate_assert_classifiable .*/  :/' \
  "unclassifiable plan entry" "plan is NOT the exact scoped" \
  git_data_host_replace_gate "$TMP/pg-d5.json"




# ── #8189: the root-key arm (Guard 4) is wired into THIS gate ─────────────────────
# The arm's own suite (test-git-data-root-key-arm.sh) holds the full matrix; these rows prove
# the replace gate reaches it on an otherwise-perfect scoped recreate.
check_rk() {  # <name> <want_rc> <needle> — runs the gate on $TMP/plan.json
  gate_check "$1" git_data_host_replace_gate "$2" "$3" "$TMP/plan.json"
}

write_plan "${PASS_SET}"
check_rk "RK1 the scoped recreate carrying both key ids => PASS through the root-key arm" 0 "git_data_root_key_arm: PASS"

write_plan "${PASS_SET}" "$(root_key_prior_state "$OTHER_KEY_PUB")"
check_rk "RK2 [Guard 4 fingerprint] right name and label, different key => refused" 1 "verdict=git_data_root_key_not_in_create reason=fingerprint"

write_plan "${PASS_SET}" "$(root_key_prior_state | jq -c '.values.root_module.resources |= map(select(.address != "data.hcloud_ssh_keys.git_data_root"))')"
check_rk "RK3 [Guard 4 presence] data source absent from prior_state => refused" 1 "verdict=git_data_root_key_not_in_create reason=data_source_absent"

SERVER_DEFAULT_ONLY='{"address":"hcloud_server.git_data","change":{"actions":["delete","create"],"after":{"ssh_keys":["1111"]},"after_unknown":{"ssh_keys":[false]}}}'
write_plan "${SERVER_DEFAULT_ONLY},${NET_REPLACE},${VA_LUKS_REPLACE},${FW_UPDATE},${HK_SET}"
check_rk "RK4 [Guard 4 membership] recreated server carries only the default key => refused" 1 "verdict=git_data_root_key_not_in_create reason=server_keys"

SERVER_REORDERED='{"address":"hcloud_server.git_data","change":{"actions":["delete","create"],"after":{"ssh_keys":["4242","1111"]},"after_unknown":{"ssh_keys":[false,false]}}}'
write_plan "${SERVER_REORDERED},${NET_REPLACE},${VA_LUKS_REPLACE},${FW_UPDATE},${HK_SET}"
check_rk "RK5 reordered ssh_keys (numeric id in the data source, strings on the server) => PASS" 0 "git_data_root_key_arm: PASS"

write_plan "${PASS_SET}"
_rk_saved="$GIT_DATA_ROOT_KEY_FINGERPRINT_FILE"
export GIT_DATA_ROOT_KEY_FINGERPRINT_FILE="$TMP/absent.fingerprint"
check_rk "RK6 missing fingerprint file => refused with reason=fingerprint_file_missing" 1 "verdict=git_data_root_key_not_in_create reason=fingerprint_file_missing"
unset GIT_DATA_ROOT_KEY_FINGERPRINT_FILE
check_rk "RK7 fingerprint env unset => refused with reason=fingerprint_file_missing (fail closed)" 1 "verdict=git_data_root_key_not_in_create reason=fingerprint_file_missing"
export GIT_DATA_ROOT_KEY_FINGERPRINT_FILE="$_rk_saved"

# SOLE-GUARD: delete the arm call from a COPY of the gate and the fingerprint-mismatch plan
# PASSES — every counter in the gate is satisfied, so the arm is the only thing refusing it.
write_plan "${PASS_SET}" "$(root_key_prior_state "$OTHER_KEY_PUB")"
cp "$TMP/plan.json" "$TMP/rk-mismatch.json"
gate_mutate_and_check "RK8 root-key arm call (the replace gate's only check on the key set)" \
  '/^    git_data_root_key_arm "\$plan_json" /d' \
  git_data_host_replace_gate "$TMP/rk-mismatch.json"

# ── (#7226, ADR-237) GUARD 4: the replace rotates AND publishes exactly the pin set ──────
# A replace that recreates the host must also re-mint tls_private_key.git_data_host_ssh (the
# key cloud-init installs as the host key) and re-publish doppler_secret.git_data_ssh_host_key
# (the pin the app and the cutover workflow verify against). A server replace that keeps the
# OLD key re-uses a key a rooted host may have exfiltrated (ADR-220 D6); a rotated key whose
# secret is not re-published leaves every pinned consumer holding a pin the host no longer
# serves. Each ABORT row differs from PASS_SET by ONE mutation.
check_hk() {  # <name> <want_rc> <needle> — runs the gate on $TMP/plan.json
  gate_check "$1" git_data_host_replace_gate "$2" "$3" "$TMP/plan.json"
}
BASE_NO_HK="${SERVER_REPLACE},${NET_REPLACE},${VA_LUKS_REPLACE},${FW_UPDATE}"

write_plan "${BASE_NO_HK},$(rc_obj 'tls_private_key.git_data_host_ssh' '"no-op"'),${HK_SECRET_UPDATE}"
check_hk "HK1 server replaced, host key no-op => ABORT" 1 "ABORT"
write_plan "${BASE_NO_HK},${HK_SECRET_UPDATE}"
check_hk "HK2 server replaced, host key absent from the plan => ABORT" 1 "ABORT"
write_plan "${BASE_NO_HK},${HK_ROTATE}"
check_hk "HK3 host key rotated, pin secret absent => ABORT" 1 "ABORT"
write_plan "${PASS_SET},$(rc_obj 'tls_private_key.git_data_host_ssh_2' '"create"')"
check_hk "HK4 a SECOND tls address created => ABORT (out of scope)" 1 "ABORT"
write_plan "${BASE_NO_HK},$(rc_obj 'tls_private_key.git_data_host_ssh' '"delete"'),${HK_SECRET_UPDATE}"
check_hk "HK5 host key delete-only (no create) => ABORT" 1 "ABORT"
write_plan "${BASE_NO_HK},${HK_ROTATE},$(rc_obj 'doppler_secret.git_data_ssh_host_key' '"delete"')"
check_hk "HK6 pin secret deleted => ABORT" 1 "ABORT"
write_plan "${BASE_NO_HK},${HK_ROTATE},$(rc_obj 'doppler_secret.git_data_ssh_host_key' '"no-op"')"
check_hk "HK7 host key rotated but pin secret no-op (stale pin) => ABORT" 1 "ABORT"

# MUST-PASS, not canonical. (i) THE FIRST ROTATION: before this PR's first replace neither
# address is in state, so -replace on the key plans a plain create and the secret is a create.
write_plan "${BASE_NO_HK},$(rc_obj 'tls_private_key.git_data_host_ssh' '"create"'),$(rc_obj 'doppler_secret.git_data_ssh_host_key' '"create"')"
check_hk "HK8 first rotation: key + pin secret create-only => PASS" 0 "PASS"
# (ii) the secret as a replace (provider-driven delete+create) is still a publication.
write_plan "${BASE_NO_HK},${HK_ROTATE},$(rc_obj 'doppler_secret.git_data_ssh_host_key' '"delete","create"')"
check_hk "HK9 pin secret replaced (delete+create) => PASS" 0 "PASS"
write_plan "${PASS_SET}"
check_hk "HK10 canonical: key replaced + pin secret update => PASS" 0 "PASS"

# SOLE-GUARD: neuter the rotation/publication requirement and HK1 (stale key) passes.
write_plan "${BASE_NO_HK},$(rc_obj 'tls_private_key.git_data_host_ssh' '"no-op"'),${HK_SECRET_UPDATE}"
cp "$TMP/plan.json" "$TMP/hk-noop.json"
gate_mutate_and_check "HK11 host-key rotation arm (the only check that the key rotates with the host)" \
  's/ && "\$hkr" -eq 1 && "\$hkp" -eq 1//' \
  git_data_host_replace_gate "$TMP/hk-noop.json"

# HK14/HK15 (#7226 review F2) the action lists are EXACT. A create-before-destroy KEY is not a
# rotation this job plans (-replace on a tls_private_key without create_before_destroy is
# ["delete","create"]); the pin SECRET's provider may order either way, so both replace
# orderings publish.
write_plan "${BASE_NO_HK},$(rc_obj 'tls_private_key.git_data_host_ssh' '"create","delete"'),${HK_SECRET_UPDATE}"
cp "$TMP/plan.json" "$TMP/hk-key-cbd.json"
check_hk "HK14 host key [\"create\",\"delete\"] => ABORT" 1 "ABORT"
write_plan "${BASE_NO_HK},${HK_ROTATE},$(rc_obj 'doppler_secret.git_data_ssh_host_key' '"create","delete"')"
check_hk "HK15 pin secret [\"create\",\"delete\"] => PASS" 0 "PASS"
# MUTATION: widen hk_key_ok to "any action list containing create" and HK14's plan passes.
gate_mutate_and_check "HK14 exact key action list (widening hk_key_ok to any list containing create)" \
  's/def hk_key_ok: (.change.actions? == \["delete","create"\]) or (.change.actions? == \["create"\]);/def hk_key_ok: (.change.actions? | index("create") != null);/' \
  git_data_host_replace_gate "$TMP/hk-key-cbd.json"

# HK12 THE GATE NEVER PRINTS PLAN VALUES. A replace plan's .change.before carries the OLD
# user_data (the old host private key) and .after the new public key; the gate's output lands
# in a public Actions log. Plant a sentinel in every before/after and read BOTH verdicts.
_hk_sentinel="HKSENTINEL$$VALUE"
jq -c --arg s "$_hk_sentinel" '.resource_changes |= map(.change.before = {"user_data":$s} | .change.after = ((.change.after // {}) + {"value":$s}))' \
  <<<"$(printf '{"prior_state":%s,"resource_changes":[%s]}' "$PRIOR_STATE" "${PASS_SET}")" > "$TMP/hk-leak-pass.json"
jq -c --arg s "$_hk_sentinel" '.resource_changes |= map(.change.before = {"user_data":$s} | .change.after = ((.change.after // {}) + {"value":$s}))' \
  <<<"$(printf '{"prior_state":%s,"resource_changes":[%s]}' "$PRIOR_STATE" "${BASE_NO_HK},${HK_ROTATE}")" > "$TMP/hk-leak-abort.json"
_hk_out_pass="$(git_data_host_replace_gate "$TMP/hk-leak-pass.json" 2>&1)"; _hk_rc_pass=$?
_hk_out_abort="$(git_data_host_replace_gate "$TMP/hk-leak-abort.json" 2>&1)"; _hk_rc_abort=$?
if [[ "$_hk_rc_pass" -eq 0 && "$_hk_rc_abort" -eq 1 && "$_hk_out_pass$_hk_out_abort" != *"$_hk_sentinel"* ]]; then
  pass "HK12 the gate prints no .change.before/.after value on PASS or ABORT"
else
  fail "HK12 the gate leaked a plan value (or the fixtures did not grade as expected: pass rc=${_hk_rc_pass}, abort rc=${_hk_rc_abort})"
fi

# HK13 THE FIRST-ROTATION PREMISE, MEASURED: `terraform plan -replace=<addr>` on an address
# absent from state plans a plain CREATE and exits 0. The property is core Terraform, not
# provider behavior, so the fixture uses the built-in terraform_data (no provider download).
if command -v terraform >/dev/null 2>&1; then
  _hkfx="$TMP/hk-replace-fixture"; mkdir -p "$_hkfx"
  printf 'resource "terraform_data" "k" {\n  input = "k"\n}\n' > "$_hkfx/main.tf"
  _hk_acts=""; _hk_prc=1
  if terraform -chdir="$_hkfx" init -input=false -backend=false >/dev/null 2>&1; then
    terraform -chdir="$_hkfx" plan -input=false -no-color -replace=terraform_data.k -out=p >/dev/null 2>&1; _hk_prc=$?
    _hk_acts="$(terraform -chdir="$_hkfx" show -json p 2>/dev/null | jq -c '[.resource_changes[] | select(.address == "terraform_data.k") | .change.actions]' 2>/dev/null)"
  fi
  if [[ "$_hk_prc" -eq 0 && "$_hk_acts" == '[["create"]]' ]]; then
    pass "HK13 -replace on an address absent from state plans a create and exits 0"
  else
    fail "HK13 -replace on an absent address did not plan a plain create (plan rc=${_hk_prc}, actions=${_hk_acts:-<none>}) — the first-rotation must-PASS row models a plan terraform does not produce"
  fi
else
  echo "SKIP (loud): HK13 terraform absent — the first-rotation premise is not re-measured here" >&2
fi

# ── ROTATE mode (#8211 PR2 / ADR-220 D6 — apply_target=git-data-host-rotate) ───────────
# The ONLY path permitted to touch the LUKS store: volume + passphrase + key move together
# (a new passphrase on a retained volume can never luksOpen). Every replace invariant still
# applies.
ROT_VOL="$(rc_obj 'hcloud_volume.git_data_luks' '"delete","create"')"
ROT_PW="$(rc_obj 'random_password.git_data_luks' '"delete","create"')"
ROT_KEY="$(rc_obj 'doppler_secret.git_data_luks_key' '"update"')"
ROT_PASS_SET="${PASS_SET},${ROT_VOL},${ROT_PW},${ROT_KEY}"

# R1: the full rotate plan passes in mode=rotate.
write_plan "${ROT_PASS_SET}"
if git_data_host_replace_gate "$TMP/plan.json" rotate >/dev/null; then
  pass "R1 rotate: host+deps+LUKS volume/passphrase/key all move -> PASS"
else
  fail "R1 rotate: the exact scoped rotate plan was refused"
fi

# R2 (must-RED): the same plan in mode=replace still refuses — the preserve backstops stand.
write_plan "${ROT_PASS_SET}"
if git_data_host_replace_gate "$TMP/plan.json" >/dev/null 2>&1; then
  fail "R2 rotate-plan-as-replace: a LUKS-touching plan PASSED as a plain replace"
else
  pass "R2 rotate-plan-as-replace: mode=replace still refuses a LUKS rotation"
fi

# R3 (must-RED): rotate missing the passphrase re-mint -> ABORT (new volume + old key).
write_plan "${PASS_SET},${ROT_VOL},${ROT_KEY}"
if git_data_host_replace_gate "$TMP/plan.json" rotate >/dev/null 2>&1; then
  fail "R3 rotate-no-passphrase: a rotate without the passphrase re-mint PASSED"
else
  pass "R3 rotate-no-passphrase: a rotation missing the passphrase re-mint refuses"
fi

# R4 (must-RED): rotate missing the key re-publish -> ABORT.
write_plan "${PASS_SET},${ROT_VOL},${ROT_PW}"
if git_data_host_replace_gate "$TMP/plan.json" rotate >/dev/null 2>&1; then
  fail "R4 rotate-no-key: a rotate without the doppler_secret re-publish PASSED"
else
  pass "R4 rotate-no-key: a rotation missing the key re-publish refuses"
fi

# R6 (must-RED): rotate missing the volume replace -> ABORT (passphrase-only is a stranding).
write_plan "${PASS_SET},${ROT_PW},${ROT_KEY}"
if git_data_host_replace_gate "$TMP/plan.json" rotate >/dev/null 2>&1; then
  fail "R6 rotate-no-volume: a passphrase re-mint without the volume replace PASSED"
else
  pass "R6 rotate-no-volume: key rotation without the fresh volume refuses"
fi

# R7 (must-RED): rotate missing the server replace -> ABORT (a bare LUKS rotate is not the D6 set).
write_plan "${NET_REPLACE},${VA_LUKS_REPLACE},${FW_UPDATE},${HK_SET},${ROT_VOL},${ROT_PW},${ROT_KEY}"
if git_data_host_replace_gate "$TMP/plan.json" rotate >/dev/null 2>&1; then
  fail "R7 rotate-no-server: a rotate that keeps the host PASSED"
else
  pass "R7 rotate-no-server: the rotate still requires the host replace"
fi

# R8 (must-RED): a bogus mode is a wiring fault — refuse, never default to a permissive arm.
write_plan "${ROT_PASS_SET}"
if git_data_host_replace_gate "$TMP/plan.json" bogus >/dev/null 2>&1; then
  fail "R8 bogus-mode: an unknown mode PASSED"
else
  pass "R8 bogus-mode: an unknown mode refuses"
fi

# R9: rotate with an out-of-scope change still aborts (the allow-set extension is closed).
write_plan "${ROT_PASS_SET},$(rc_obj 'hcloud_volume.other' '"create"')"
if git_data_host_replace_gate "$TMP/plan.json" rotate >/dev/null 2>&1; then
  fail "R9 rotate-oos: an out-of-scope change passed the rotate arm"
else
  pass "R9 rotate-oos: out_of_scope still binds in rotate mode"
fi

# ── RETIRED ADDRESSES (#11194) — the plaintext pair is in NO allow-set (replace and rotate) ───
# hcloud_volume.git_data and hcloud_volume_attachment.git_data were destroyed at the provider on
# 2026-10-27 and left the HCL. The gate no longer demands them, and any positive action on either is
# `out_of_scope` (they sit outside def allow:). ONE array drives every row, so a third retired
# address is one array entry, not a hand-written block (a hand-written per-instance row set is the
# shape that rots). Each ABORT row is pinned to the arm text it must produce (`out_of_scope=1 `, the
# counter echo) and is paired with the SAME plan carrying the address as a `no-op`, which must PASS:
# without the control an ABORT could come from any unrelated failure.
RETIRED_ADDRS=(hcloud_volume.git_data hcloud_volume_attachment.git_data)
for _ra in "${RETIRED_ADDRS[@]}"; do
  for _rmode in replace rotate; do
    if [[ "$_rmode" == rotate ]]; then _rbase="${ROT_PASS_SET}"; else _rbase="${PASS_SET}"; fi
    write_plan "${_rbase},$(rc_obj "$_ra" '"no-op"')"
    gate_check "RA control (${_rmode}): ${_ra} as a no-op beside the canonical plan -> PASS" git_data_host_replace_gate 0 "PASS" "$TMP/plan.json" "$_rmode"
    for _rverb in create update delete forget; do
      write_plan "${_rbase},$(rc_obj "$_ra" "\"${_rverb}\"")"
      gate_check "RA (${_rmode}): ${_ra} ${_rverb} -> ABORT on out_of_scope" git_data_host_replace_gate 1 "out_of_scope=1 " "$TMP/plan.json" "$_rmode"
    done
  done
done

# ── POST-APPLY BACKSTOP (#10137) ───────────────────────────────────────────────────────
# git_data_host_post_apply_assert re-reads the SAVED plan after `terraform apply` (the apply step
# in job git_data_host_replace sources it). The old inline loop asserted the data volumes preserved
# in both modes, so the rotate dispatch (which replaces hcloud_volume.git_data_luks on purpose)
# failed its own job after a successful apply. The volume assertion is now per mode: replace = the
# LUKS volume preserved, rotate = none (the pre-apply gate owns luks_volume_rotated). Everything
# else (private NIC create, the LUKS store-attachment create, readable/classifiable plan,
# fail-closed mode) holds in both modes.
PA_NIC="$(rc_obj 'hcloud_server_network.git_data' '"delete","create"')"
PA_ATT_LUKS="$(rc_obj 'hcloud_volume_attachment.git_data_luks' '"delete","create"')"
PA_LUKS_DEL="$(rc_obj 'hcloud_volume.git_data_luks' '"delete"')"

# PA1 (must-PASS): replace, the LUKS volume preserved by omission (the canonical shape).
write_plan "${PASS_SET}"
gate_check "PA1 replace + LUKS volume absent -> PASS" git_data_host_post_apply_assert 0 "LUKS data volume preserved" "$TMP/plan.json" replace
# PA1b (must-PASS, non-canonical): the volumes explicitly present as no-op.
write_plan "${PASS_SET},$(rc_obj 'hcloud_volume.git_data' '"no-op"'),$(rc_obj 'hcloud_volume.git_data_luks' '"no-op"')"
gate_check "PA1b control: no-op on a retired address (and the LUKS volume) passes by design -> PASS" git_data_host_post_apply_assert 0 "LUKS data volume preserved" "$TMP/plan.json" replace
# PA2 (must-PASS, the #10137 repro): rotate legitimately replaces the LUKS volume.
write_plan "${ROT_PASS_SET}"
gate_check "PA2 rotate + LUKS volume delete+create (the #10137 repro) -> PASS" git_data_host_post_apply_assert 0 "LUKS volume replaced as intended" "$TMP/plan.json" rotate
# PA4 (issue row 2): plain replace + LUKS delete -> ABORT naming the LUKS volume.
write_plan "${PASS_SET},${PA_LUKS_DEL}"
gate_check "PA4 replace + LUKS volume delete -> ABORT" git_data_host_post_apply_assert 1 "hcloud_volume.git_data_luks shows 1 delete/forget" "$TMP/plan.json" replace
# PA4c: a rotate plan graded as replace is refused (the mode, not the plan, decides).
write_plan "${ROT_PASS_SET}"
gate_check "PA4c rotate plan graded as replace -> ABORT" git_data_host_post_apply_assert 1 "hcloud_volume.git_data_luks shows 1 delete/forget" "$TMP/plan.json" replace

# PA5 (issue row 3): empty resource_changes must not pass, in both modes. The readable and
# classifiable arms pass {"resource_changes":[]}, so presence comes from the positive creates.
write_plan ""
gate_check "PA5 replace + empty resource_changes -> ABORT naming the missing NIC create" git_data_host_post_apply_assert 1 "hcloud_server_network.git_data shows no create" "$TMP/plan.json" replace
gate_check "PA5 rotate + empty resource_changes -> ABORT naming the missing NIC create" git_data_host_post_apply_assert 1 "hcloud_server_network.git_data shows no create" "$TMP/plan.json" rotate
printf '{"resource_changes":null}' > "$TMP/plan.json"
gate_check "PA5 resource_changes null -> ABORT (readable arm)" git_data_host_post_apply_assert 1 "no resource_changes array" "$TMP/plan.json" rotate
printf '{}' > "$TMP/plan.json"
gate_check "PA5 resource_changes absent -> ABORT (readable arm)" git_data_host_post_apply_assert 1 "no resource_changes array" "$TMP/plan.json" replace
write_plan "${PASS_SET},$(rc_obj 'hcloud_volume.workspaces' '')"
gate_check "PA5 entry with an empty actions array -> ABORT (classifiable arm)" git_data_host_post_apply_assert 1 "unclassifiable plan entry" "$TMP/plan.json" replace

# PA6: each positive create is load-bearing, in isolation.
write_plan "${SERVER_REPLACE},${PA_ATT_LUKS}"
gate_check "PA6 NIC create missing -> ABORT" git_data_host_post_apply_assert 1 "hcloud_server_network.git_data shows no create" "$TMP/plan.json" replace
write_plan "${SERVER_REPLACE},${PA_NIC}"
gate_check "PA6 LUKS attachment create missing -> ABORT" git_data_host_post_apply_assert 1 "hcloud_volume_attachment.git_data_luks shows no create" "$TMP/plan.json" replace
write_plan "${SERVER_REPLACE},${PA_NIC},$(rc_obj 'hcloud_volume_attachment.git_data_luks' '"update"')"
gate_check "PA6 LUKS attachment present but not created -> ABORT" git_data_host_post_apply_assert 1 "hcloud_volume_attachment.git_data_luks shows no create" "$TMP/plan.json" rotate

# PA6b: the NIC create must be a CREATE — a delete-only or update-only NIC entry is not re-attached.
write_plan "${SERVER_REPLACE},${PA_ATT_LUKS},$(rc_obj 'hcloud_server_network.git_data' '"delete"')"
gate_check "PA6b NIC present with delete only -> ABORT" git_data_host_post_apply_assert 1 "hcloud_server_network.git_data shows no create" "$TMP/plan.json" replace
write_plan "${SERVER_REPLACE},${PA_ATT_LUKS},$(rc_obj 'hcloud_server_network.git_data' '"update"')"
gate_check "PA6b NIC present with update only -> ABORT" git_data_host_post_apply_assert 1 "hcloud_server_network.git_data shows no create" "$TMP/plan.json" rotate

# PA2b (must-PASS, documents the ruling): rotate asserts nothing about any volume after the apply —
# the pre-apply gate owns luks_volume_rotated. A rotate-graded plan with the LUKS volume absent
# therefore passes this backstop.
write_plan "${PASS_SET}"
gate_check "PA2b rotate + LUKS volume absent -> PASS (the pre-apply gate owns the rotation proof)" git_data_host_post_apply_assert 0 "LUKS volume replaced as intended" "$TMP/plan.json" rotate

# PA3c: the LUKS volume address is matched by SHAPE — an indexed or module-prefixed address, or a
# create-before-destroy ordering, must not count zero and pass.
# Module-prefixed shapes carry the plan's native type/name (a real plan always does); the module
# instance key holds a dot and the index key a ], which an address pattern would mis-parse.
_pa_native() { printf '{"address":"%s","type":"hcloud_volume","name":"%s","change":{"actions":["delete"]}}' "$1" "$2"; }
write_plan "${PASS_SET},$(_pa_native 'module.store.hcloud_volume.git_data_luks' git_data_luks)"
gate_check "PA3c replace + module-prefixed LUKS volume delete -> ABORT" git_data_host_post_apply_assert 1 "hcloud_volume.git_data_luks shows 1 delete/forget" "$TMP/plan.json" replace
write_plan "${PASS_SET},$(_pa_native 'module.store[\"a.b\"].hcloud_volume.git_data_luks' git_data_luks)"
gate_check "PA3c replace + module instance key with a dot, LUKS volume delete -> ABORT" git_data_host_post_apply_assert 1 "hcloud_volume.git_data_luks shows 1 delete/forget" "$TMP/plan.json" replace
write_plan "${PASS_SET},$(rc_obj 'hcloud_volume.git_data_luks[\"a]b\"]' '"delete"')"
gate_check "PA3c replace + index key containing ] on the LUKS volume delete -> ABORT" git_data_host_post_apply_assert 1 "hcloud_volume.git_data_luks shows 1 delete/forget" "$TMP/plan.json" replace
write_plan "${PASS_SET},$(rc_obj 'hcloud_volume.git_data_luks' '"create","delete"')"
gate_check "PA3c replace + LUKS volume create-before-destroy -> ABORT" git_data_host_post_apply_assert 1 "hcloud_volume.git_data_luks shows 1 delete/forget" "$TMP/plan.json" replace
write_plan "${PASS_SET},$(rc_obj 'hcloud_volume.git_data_luks[1]' '"delete"')"
gate_check "PA3c replace + indexed LUKS volume delete -> ABORT" git_data_host_post_apply_assert 1 "hcloud_volume.git_data_luks shows 1 delete/forget" "$TMP/plan.json" replace
# The rotate arm replaces the LUKS volume on purpose: a LUKS-volume delete is no refusal there.
write_plan "${PASS_SET},$(_pa_native 'module.store.hcloud_volume.git_data_luks' git_data_luks)"
gate_check "PA3c rotate + native LUKS volume delete is no refusal (rotate replaces it on purpose)" git_data_host_post_apply_assert 0 "LUKS volume replaced as intended" "$TMP/plan.json" rotate
write_plan "${ROT_PASS_SET}"
gate_check "PA3c rotate + LUKS volume delete+create -> PASS" git_data_host_post_apply_assert 0 "LUKS volume replaced as intended" "$TMP/plan.json" rotate

# PA7: the mode is a wiring input (the plan step's gate_mode output). Unknown, empty or absent
# refuses with a distinct message, never a permissive default, and never reads the plan as a pass.
write_plan "${ROT_PASS_SET}"
gate_check "PA7 empty mode -> ABORT as a wiring fault" git_data_host_post_apply_assert 1 "unknown mode '' — wiring fault" "$TMP/plan.json" ""
gate_check "PA7 bogus mode -> ABORT as a wiring fault" git_data_host_post_apply_assert 1 "unknown mode 'bogus' — wiring fault" "$TMP/plan.json" bogus
gate_check "PA7 upper-case REPLACE -> ABORT (exact match only)" git_data_host_post_apply_assert 1 "unknown mode 'REPLACE' — wiring fault" "$TMP/plan.json" REPLACE
gate_check "PA7 near-miss mode rotat -> ABORT (no glob or prefix match)" git_data_host_post_apply_assert 1 "unknown mode 'rotat' — wiring fault" "$TMP/plan.json" rotat
gate_check "PA7 near-miss mode replace-x -> ABORT (no glob or prefix match)" git_data_host_post_apply_assert 1 "unknown mode 'replace-x' — wiring fault" "$TMP/plan.json" replace-x
# The echoed mode is sanitized and capped: a newline-bearing value cannot inject a line-leading
# annotation (the fixture is short enough to survive the 16-char cap, so dropping the sanitization
# is visible), and a long value is truncated.
_pa7_inj="$(git_data_host_post_apply_assert "$TMP/plan.json" $'\n::error::x' 2>&1 || true)"
if [[ "$_pa7_inj" == *$'\n::error::'* || "$_pa7_inj" != *"unknown mode '???error??x' — wiring fault"* ]]; then fail "PA7 a newline in the mode was not neutralized in the echoed message"; else pass; fi
_pa7_long="$(git_data_host_post_apply_assert "$TMP/plan.json" "$(printf 'x%.0s' {1..40})" 2>&1 || true)"
if [[ "$_pa7_long" != *"unknown mode 'xxxxxxxxxxxxxxxx' — wiring fault"* ]]; then fail "PA7 a 40-character mode was not truncated to 16 in the echoed message"; else pass; fi

# PA8: output discipline — the function prints addresses and counts, never .change.before/after.
# One sentinel per refusal arm (volume, NIC, attachment); a leak in any arm is a leak. The volume arm
# only exists in replace mode now (the LUKS volume), so its sentinel row grades under replace.
write_plan "${PASS_SET},$(printf '{"address":"hcloud_volume.git_data_luks","change":{"actions":["delete"],"before":{"user_data":"PA8-SENTINEL-OLD-USER-DATA"}}}')"
_pa8="$(git_data_host_post_apply_assert "$TMP/plan.json" replace 2>&1 || true)"
if [[ "$_pa8" == *"PA8-SENTINEL-OLD-USER-DATA"* || "$_pa8" != *"hcloud_volume.git_data_luks shows 1"* ]]; then fail "PA8 volume arm leaked a .change.before value (or did not refuse)"; else pass; fi
write_plan "${SERVER_REPLACE},${PA_ATT_LUKS},$(printf '{"address":"hcloud_server_network.git_data","change":{"actions":["delete"],"before":{"user_data":"PA8-SENTINEL-OLD-USER-DATA"}}}')"
_pa8="$(git_data_host_post_apply_assert "$TMP/plan.json" replace 2>&1 || true)"
if [[ "$_pa8" == *"PA8-SENTINEL-OLD-USER-DATA"* || "$_pa8" != *"hcloud_server_network.git_data shows no create"* ]]; then fail "PA8 NIC arm leaked a .change.before value (or did not refuse)"; else pass; fi
write_plan "${SERVER_REPLACE},${PA_NIC},$(printf '{"address":"hcloud_volume_attachment.git_data_luks","change":{"actions":["delete"],"before":{"user_data":"PA8-SENTINEL-OLD-USER-DATA"}}}')"
_pa8="$(git_data_host_post_apply_assert "$TMP/plan.json" replace 2>&1 || true)"
if [[ "$_pa8" == *"PA8-SENTINEL-OLD-USER-DATA"* || "$_pa8" != *"hcloud_volume_attachment.git_data_luks shows no create"* ]]; then fail "PA8 attachment arm leaked a .change.before value (or did not refuse)"; else pass; fi

# PM2-PM6 (sole-guard) and PM7 (layered), Guard Contract #10137: neuter each arm of the post-apply
# backstop on a COPY of the lib and prove the fixture that exercises it is then let through. Each row's sed must change the
# copy (gate_mutate_and_check refuses a byte-identical mutant, so a drifted expression cannot pass
# vacuously). Fixtures are single-defect: every other requirement is satisfied.
write_plan "${PASS_SET},${PA_LUKS_DEL}"; cp "$TMP/plan.json" "$TMP/pm2.json"
gate_mutate_and_check "PM2 replace-only LUKS volume check (turned into a no-op)" \
  's/^  if \[\[ "\$mode" == replace \]\]; then/  if false; then/' \
  git_data_host_post_apply_assert "$TMP/pm2.json" replace
write_plan "${SERVER_REPLACE},${PA_ATT_LUKS}"; cp "$TMP/plan.json" "$TMP/pm3.json"
gate_mutate_and_check "PM3 private NIC create assertion (the empty-plan guard's first member)" \
  's/^  if \[\[ ! "\$nic_creates" =~ \^\[1-9\]\[0-9\]\*\$ \]\]; then/  if false; then/' \
  git_data_host_post_apply_assert "$TMP/pm3.json" replace
write_plan "${SERVER_REPLACE},${PA_NIC}"; cp "$TMP/plan.json" "$TMP/pm4.json"
gate_mutate_and_check "PM4 store-attachment create assertion" \
  's/^  if \[\[ ! "\$att_creates" =~ \^\[1-9\]\[0-9\]\*\$ \]\]; then/  if false; then/' \
  git_data_host_post_apply_assert "$TMP/pm4.json" replace
write_plan "${ROT_PASS_SET}"; cp "$TMP/plan.json" "$TMP/pm5.json"
gate_mutate_and_check "PM5 unknown-mode arm (turned into a permissive default)" \
  's/^      return 1 ;;$/      : ;;/' \
  git_data_host_post_apply_assert "$TMP/pm5.json" bogus
write_plan "${PASS_SET},$(rc_obj 'hcloud_volume.workspaces' '')"; cp "$TMP/plan.json" "$TMP/pm6.json"
gate_mutate_and_check "PM6 classifiability call in the post-apply assert (sole guard on an empty-actions entry)" \
  's/^  plan_gate_assert_classifiable "git_data_host_post_apply_assert".*/  :/' \
  git_data_host_post_apply_assert "$TMP/pm6.json" replace
printf '{"resource_changes":null}' > "$TMP/pm7.json"
gate_mutate_layered "PM7 readable call in the post-apply assert (hands off to the classifiable arm, never to PASS)" \
  's/^  plan_gate_assert_readable     "git_data_host_post_apply_assert".*/  :/' \
  "no resource_changes array" "unclassifiable plan entry" \
  git_data_host_post_apply_assert "$TMP/pm7.json" replace

# ANTI-VACUITY FLOOR (#6997). Nothing else asserts that the assertions RAN. Every
# non-vacuity mechanism in this suite lives inside a helper — the `cmp -s` mutation floors,
# the layered contract's unmutated control, the preamble-distinctive anchors — so deleting
# the CALLS to those helpers silences all of them at once while the suite still exits 0,
# because the only merge gate is the `fails -eq 0` expression below and CI reads only the
# exit code. Measured: removing one arm block took a sibling suite from 13 assertions to 8,
# still exit 0.
#
# DELIBERATELY SELF-CONTAINED — bash builtins and this suite's own counters only, no
# harness function. The first version called a helper from gate-suite-harness.sh and the
# harness `source` lived INSIDE the arm block, so deleting the arms also undefined the
# floor: it exited 127 under `set -uo pipefail`, recorded nothing, and the suite passed. A
# floor that depends on the thing it guards is not a floor.
#
# A FLOOR, NOT EQUALITY — the count is developer-incremented, so `-eq` would redden the
# suite on every legitimately-added assertion and train people to bump it unread.
_ran=$((passes + fails))
if [[ "$_ran" -lt 112 ]]; then
  fails=$((fails + 1))
  printf '  FAIL ANTI-VACUITY: only %s assertions ran, floor is 112 (HK13 skips without terraform). Arms were deleted, skipped, or the suite exited early.\n' "$_ran"
else
  printf '  ok   anti-vacuity floor: %s assertions ran (floor 112)\n' "$_ran"
fi

echo ""
echo "=== test-git-data-host-replace-gate.sh: ${passes} passed, ${fails} failed ==="
[ "$fails" -eq 0 ] || exit 1
