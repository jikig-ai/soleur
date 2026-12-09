#!/usr/bin/env bash
# Tests for tests/scripts/lib/inngest-host-replace-gate.sh (sourced by the
# inngest_host_replace job in .github/workflows/apply-web-platform-infra.yml, #6197).
#
# The gate reads a `terraform show -json <plan>` document and PASSes (rc=0) iff the plan
# is EXACTLY the scoped inngest-host recreate: hcloud_server.inngest + its 2 id-referencing
# dependents replaced, the Redis AOF volume preserved, and no out-of-scope change.
#
# Non-vacuity discipline (RED-verification for a gating primitive): each FAIL fixture
# differs from the PASS fixture by ONE mutation of the exact class the gate must catch,
# so a gate that ignored that class would wrongly pass. Deterministic; no network.
# All fixtures are SYNTHESIZED (cq-test-fixtures-synthesized-only) — no captured real plan.
#
# Run: bash tests/scripts/test-inngest-host-replace-gate.sh

set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/scripts/lib/inngest-host-replace-gate.sh
source "${DIR}/lib/inngest-host-replace-gate.sh"

passes=0
fails=0
pass() { passes=$((passes + 1)); }
fail() { fails=$((fails + 1)); echo "FAIL: $1" >&2; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# A resource_change object with the given address + actions array.
rc_obj() { printf '{"address":"%s","change":{"actions":[%s]}}' "$1" "$2"; }
# A token resource_change that also carries the planned `access` (#11831: the gate pins it on any
# plan entry that creates the token). `access` is a configured literal, so it is present in .after at
# plan time even on a first replace.
tok_obj() { printf '{"address":"%s","change":{"actions":[%s],"after":{"access":"%s"}}}' "$1" "$2" "$3"; }

# The 4 allowed replaces (server + 2 id-referencing dependents + the token whose ForceNew
# access change CAUSES the recreate, #6178), each delete+create.
# #8754: the replacement server carries the deny-all firewall in firewall_ids at create, and the
# firewall rides the plan as a no-op dependency whose id the gate reads. Synthesized id.
FW_ID=424242
FW_NOOP="{\"address\":\"hcloud_firewall.inngest\",\"change\":{\"actions\":[\"no-op\"],\"before\":{\"id\":\"${FW_ID}\"},\"after\":{\"id\":\"${FW_ID}\"}}}"
srv_replace() { printf '{"address":"hcloud_server.inngest","change":{"actions":["delete","create"],"after":%s}}' "$1"; }
SERVER_REPLACE="$(srv_replace "{\"firewall_ids\":[${FW_ID}]}"),${FW_NOOP}"
NET_REPLACE="$(rc_obj 'hcloud_server_network.inngest' '"delete","create"')"
VA_REPLACE="$(rc_obj 'hcloud_volume_attachment.inngest_redis_luks' '"delete","create"')"
TOKEN_REPLACE="$(tok_obj 'doppler_service_token.inngest' '"delete","create"' 'read')"

write_plan() { printf '{"resource_changes":[%s]}' "$1" > "$TMP/plan.json"; }

# --- Test 1: PASS — the exact scoped recreate (server + 2 deps + token, volume preserved) ---
write_plan "${SERVER_REPLACE},${NET_REPLACE},${VA_REPLACE},${TOKEN_REPLACE}"
if inngest_host_replace_gate "$TMP/plan.json" >/dev/null; then
  pass
else
  fail "T1: exact scoped inngest recreate (incl. token ForceNew) should PASS (rc=0)"
fi

# --- Test 1b: PASS — server + deps WITHOUT the token (a cloud-init-only recreate, e.g. the
#     #6887 allowlist edit) is still exactly scoped. Admitting the token did not make it
#     MANDATORY — it is permitted, not required. ---
write_plan "${SERVER_REPLACE},${NET_REPLACE},${VA_REPLACE}"
if inngest_host_replace_gate "$TMP/plan.json" >/dev/null; then
  pass
else
  fail "T1b: a cloud-init-only recreate (no token change) should still PASS (rc=0)"
fi

# --- Test 1c: FAIL (non-vacuity for the allow-set widening) — a DIFFERENT doppler token must
#     still ABORT. Proves the allow-set is EXACT-equality, not a substring/prefix match on
#     'doppler_service_token' that would admit any token (e.g. the read/write arm-write token,
#     which must NEVER ride a host replace). ---
OTHER_TOKEN="$(rc_obj 'doppler_service_token.inngest_arm_write' '"delete","create"')"
write_plan "${SERVER_REPLACE},${NET_REPLACE},${VA_REPLACE},${OTHER_TOKEN}"
if inngest_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T1c: a non-inngest doppler_service_token change must ABORT (rc=1) — allow-set is exact-equality"
else
  pass
fi

# --- Flip-token split (ADR-282 addendum 2026-10-30, #9927 item 4). The FLIP token is a SECOND
#     doppler_service_token upstream of the server's user_data, admitted by exact equality like the
#     boot token. On the first replace after the split the boot token is delete+create (its `access`
#     is ForceNew) and the flip token is a plain create; a later flip-only rotation is delete+create.
#     The plan is STILL required to replace the server, so admitting the address cannot let a
#     destructive plan through (T1h pins that direction). ---
FLIP_CREATE="$(tok_obj 'doppler_service_token.inngest_flip' '"create"' 'read/write')"
FLIP_REPLACE="$(tok_obj 'doppler_service_token.inngest_flip' '"delete","create"' 'read/write')"

# --- Test 1d: PASS — the first replace after the split: server + deps, boot token delete+create,
#     flip token create. ---
write_plan "${SERVER_REPLACE},${NET_REPLACE},${VA_REPLACE},${TOKEN_REPLACE},${FLIP_CREATE}"
if inngest_host_replace_gate "$TMP/plan.json" >/dev/null; then
  pass
else
  fail "T1d: server replace + boot token delete/create + flip token create should PASS (rc=0)"
fi

# --- Test 1e: PASS — a flip-token rotation: flip delete+create with the server replaced. ---
write_plan "${SERVER_REPLACE},${NET_REPLACE},${VA_REPLACE},${FLIP_REPLACE}"
if inngest_host_replace_gate "$TMP/plan.json" >/dev/null; then
  pass
else
  fail "T1e: server replace + flip token delete/create should PASS (rc=0)"
fi

# --- Test 1f: FAIL — a LOOKALIKE address after a compliant flip token must still ABORT (exact
#     equality, mirrors T1c: a prefix/substring match on `inngest_flip` would admit it). ---
LOOKALIKE_TOKEN="$(rc_obj 'doppler_service_token.inngest_flip_x' '"create"')"
write_plan "${SERVER_REPLACE},${NET_REPLACE},${VA_REPLACE},${FLIP_CREATE},${LOOKALIKE_TOKEN}"
if inngest_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T1f: doppler_service_token.inngest_flip_x (lookalike) must ABORT (rc=1) — allow-set is exact-equality"
else
  pass
fi

# --- Test 1g: FAIL — the flip token is created but the server is NOT replaced. The token alone
#     must never be a path to a green plan (fixture direction). ---
write_plan "$(rc_obj 'hcloud_server.inngest' '"no-op"'),${FLIP_CREATE}"
if inngest_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T1g: a flip token create WITHOUT a server replace must ABORT (rc=1)"
else
  pass
fi

# --- Test 1h: MUTATION — delete the address from the gate's def allow in a COPY and the T1d plan
#     must ABORT. Proves T1d is graded by the allow-set entry, not by something incidental (a
#     gate that admitted every doppler_service_token would pass T1d AND T1c's twin, so T1c/T1f
#     cover the other direction). The copy is sourced in a subshell so the real gate stays loaded. ---
MUT="$TMP/mut"; mkdir -p "$MUT"
cp "${DIR:?}/lib/inngest-host-replace-gate.sh" "${DIR:?}/lib/plan-gate-preamble.sh" "${MUT:?}/"
sed -i '/"doppler_service_token\.inngest_flip"/d' "$MUT/inngest-host-replace-gate.sh"
if cmp -s "${DIR}/lib/inngest-host-replace-gate.sh" "$MUT/inngest-host-replace-gate.sh"; then
  fail "T1h: HARNESS ABORT — the mutation did not land (the gate does not name doppler_service_token.inngest_flip)"
else
  write_plan "${SERVER_REPLACE},${NET_REPLACE},${VA_REPLACE},${TOKEN_REPLACE},${FLIP_CREATE}"
  _t1h_rc=0; _t1h_out="$( source "$MUT/inngest-host-replace-gate.sh"; inngest_host_replace_gate "$TMP/plan.json" 2>&1 )" || _t1h_rc=$?
  if [[ "$_t1h_rc" -eq 0 ]]; then
    fail "T1h: with the address removed from def allow, the T1d plan must ABORT (the allow-set entry is what admits it)"
  elif [[ "$_t1h_out" != *"reason=inngest_out_of_scope_changes"* ]]; then
    fail "T1h: the T1d plan aborted for the wrong reason with the address removed (want inngest_out_of_scope_changes): ${_t1h_out}"
  else
    pass
  fi
fi

# --- Tests 1i-1p (CTO R10, review round): PER-ADDRESS ACTIONS for BOTH Doppler tokens. Allow-set
#     membership only says an address may appear; `doppler_token_touched` says what it may do
#     (no-op | create | replace). Each ABORT fixture is the compliant T1d plan with ONE token action
#     swapped, so a gate that ignored the class would pass it. The reason token is asserted too: an
#     ABORT for the wrong counter would hide a counter that does not fire. ---
BASE_PLAN="${SERVER_REPLACE},${NET_REPLACE},${VA_REPLACE}"
expect_token_abort() { # <label> <token resource_change objects>
  write_plan "${BASE_PLAN},$2"
  local out; out=$(inngest_host_replace_gate "$TMP/plan.json" 2>&1); local rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"reason=doppler_token_touched"* ]]; then pass
  else fail "$1: must ABORT with reason=doppler_token_touched (rc=${rc}): ${out}"; fi
}
expect_token_pass() { # <label> <token resource_change objects>
  write_plan "${BASE_PLAN},$2"
  if inngest_host_replace_gate "$TMP/plan.json" >/dev/null; then pass
  else fail "$1: must PASS (rc=0)"; fi
}
expect_token_abort "T1i: flip token update"  "$(rc_obj 'doppler_service_token.inngest_flip' '"update"')"
expect_token_abort "T1j: flip token delete"  "$(rc_obj 'doppler_service_token.inngest_flip' '"delete"')"
expect_token_abort "T1k: flip token forget"  "$(rc_obj 'doppler_service_token.inngest_flip' '"forget"')"
expect_token_abort "T1l: boot token forget"  "$(rc_obj 'doppler_service_token.inngest' '"forget"')"
expect_token_abort "T1m: boot token update"  "$(rc_obj 'doppler_service_token.inngest' '"update"')"
expect_token_pass  "T1n: flip token create"        "$(tok_obj 'doppler_service_token.inngest_flip' '"create"' 'read/write')"
expect_token_pass  "T1o: flip token delete+create" "$(tok_obj 'doppler_service_token.inngest_flip' '"delete","create"' 'read/write')"
expect_token_pass  "T1p: boot token no-op"         "$(rc_obj 'doppler_service_token.inngest' '"no-op"')"
expect_token_pass  "T1o2: boot token create+delete (either replace order)" "$(tok_obj 'doppler_service_token.inngest' '"create","delete"' 'read')"
expect_token_pass  "T1o3: flip token create+delete (either replace order)" "$(tok_obj 'doppler_service_token.inngest_flip' '"create","delete"' 'read/write')"

# --- Test 1q: MUTATION — drop the doppler_token_touched PASS conjunct in a COPY: the T1k plan (flip
#     forget, which the allow-set alone admits) must then PASS, proving the counter is what aborts it. ---
MUT2="$TMP/mut2"; mkdir -p "$MUT2"
cp "${DIR:?}/lib/inngest-host-replace-gate.sh" "${DIR:?}/lib/plan-gate-preamble.sh" "${MUT2:?}/"
sed -i 's/ \&\& "\$dtt" -eq 0//' "$MUT2/inngest-host-replace-gate.sh"
if cmp -s "${DIR}/lib/inngest-host-replace-gate.sh" "$MUT2/inngest-host-replace-gate.sh"; then
  fail "T1q: HARNESS ABORT — the mutation did not land (the gate has no '\$dtt -eq 0' conjunct)"
else
  write_plan "${BASE_PLAN},$(rc_obj 'doppler_service_token.inngest_flip' '"forget"')"
  if ( source "$MUT2/inngest-host-replace-gate.sh"; inngest_host_replace_gate "$TMP/plan.json" >/dev/null ); then
    pass
  else
    fail "T1q: with the dtt conjunct removed the flip-forget plan should PASS (proves the counter is the only thing aborting it)"
  fi
fi

# --- Test 1r: the counter's WIRING. T1q proves the PASS conjunct; this proves the counter is also in
#     plan_gate_assert_numeric. Without that member an uncomputed counter is the empty string and
#     [[ "" -eq 0 ]] is TRUE, so a jq that stops emitting it would let a token update through.
#     (a) source pin on the assert call; (b) behavioural twin of C16: with the counter emptied the gate
#     must ABORT naming it, on an otherwise COMPLIANT plan (so nothing else can be the aborting counter). ---
GATE_CODE_ONE_LINE="$(grep -v '^[[:space:]]*#' "${DIR:?}/lib/inngest-host-replace-gate.sh" | tr '\n' ' ')"
if grep -q 'plan_gate_assert_numeric[^;]*"doppler_token_touched=\${dtt}"' <<<"$GATE_CODE_ONE_LINE"; then
  pass
else
  fail "T1r: doppler_token_touched is not a member of the plan_gate_assert_numeric call (an uncomputed counter would coerce to zero)"
fi
write_plan "${BASE_PLAN},$(rc_obj 'doppler_service_token.inngest' '"no-op"')"
awk -v n="jq -r '.doppler_token_touched'" '{ if (index($0, n)) sub(n, "jq -r '"'"'empty'"'"'"); print }' "${DIR:?}/lib/inngest-host-replace-gate.sh" > "$TMP/mutated-dtt.sh"
if cmp -s "$TMP/mutated-dtt.sh" "${DIR:?}/lib/inngest-host-replace-gate.sh"; then
  fail "T1r2: the empty-dtt mutation matched NOTHING in the gate; the extraction shape drifted"
else
  _rc=0; _out="$(bash -c "source '${DIR:?}/lib/plan-gate-preamble.sh'; source '$TMP/mutated-dtt.sh'; inngest_host_replace_gate '$TMP/plan.json'" 2>&1)" || _rc=$?
  if [[ "$_rc" -eq 1 && "$_out" == *"counter parse failed"* && "$_out" == *"doppler_token_touched=''"* ]]; then
    pass
  else
    fail "T1r2: an empty doppler_token_touched must ABORT naming it (rc=${_rc}): ${_out}"
  fi
fi

# --- Tests 1s-1x, 1r3, 1y-1z (#11831): the ACCESS PIN. `doppler_token_touched` constrains the ACTION on
#     both token addresses and says nothing about the access LEVEL. A flip token minted `read`, or a boot
#     token left `read/write`, is only caught today by the owner's pre-go read of inngest-host.tf; if
#     missed it surfaces as repeated unexpected-exit(from=flushed) rows after op=resume with the
#     scheduler already started. The gate now pins `.change.after.access` on any plan entry that
#     CREATES the token (create, delete+create, create+delete): flip == "read/write", boot == "read".
#     A missing/unreadable after.access reads as "" and fails closed. A no-op token is not judged. ---
expect_access_abort() { # <label> <token resource_change objects> [expected offender text on the ABORT output]
  write_plan "${BASE_PLAN},$2"
  local out; out=$(inngest_host_replace_gate "$TMP/plan.json" 2>&1); local rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"reason=doppler_token_access"* && ( -z "${3-}" || "$out" == *"$3"* ) ]]; then pass
  else fail "$1: must ABORT with reason=doppler_token_access${3:+ naming '$3'} (rc=${rc}): ${out}"; fi
}
expect_access_abort "T1s: flip token create minted read"            "$(tok_obj 'doppler_service_token.inngest_flip' '"create"' 'read')" "doppler_service_token.inngest_flip want=read/write got=read"
expect_access_abort "T1t: flip token delete+create minted read"     "$(tok_obj 'doppler_service_token.inngest_flip' '"delete","create"' 'read')"
expect_access_abort "T1u: boot token delete+create left read/write" "$(tok_obj 'doppler_service_token.inngest' '"delete","create"' 'read/write')" "doppler_service_token.inngest want=read got=read/write"
expect_access_abort "T1v: flip token create with after absent (fail closed)" "$(rc_obj 'doppler_service_token.inngest_flip' '"create"')" "got=<absent>"
expect_access_abort "T1w: flip token create with after.access absent (fail closed)" '{"address":"doppler_service_token.inngest_flip","change":{"actions":["create"],"after":{}}}'
expect_token_pass   "T1x: boot token create minted read"            "$(tok_obj 'doppler_service_token.inngest' '"create"' 'read')"
# Review (test-design seat): the REAL first-replace shape carries BOTH tokens, and a gate that judged only
# the first (or only one address) would pass every single-token row above. One token right, one wrong, in
# both orders; the create+delete replace order for each token; and the boot-token fail-closed twins.
BOOT_OK="$(tok_obj 'doppler_service_token.inngest' '"delete","create"' 'read')"
FLIP_OK="$(tok_obj 'doppler_service_token.inngest_flip' '"create"' 'read/write')"
expect_access_abort "T1aa: both tokens, boot right and flip minted read"      "${BOOT_OK},$(tok_obj 'doppler_service_token.inngest_flip' '"create"' 'read')" "inngest_flip want=read/write got=read"
expect_access_abort "T1ab: both tokens, flip right and boot left read/write"  "$(tok_obj 'doppler_service_token.inngest' '"delete","create"' 'read/write'),${FLIP_OK}" "doppler_service_token.inngest want=read got=read/write"
expect_access_abort "T1ac: flip token create+delete (other replace order) minted read" "$(tok_obj 'doppler_service_token.inngest_flip' '"create","delete"' 'read')"
expect_access_abort "T1ad: boot token create+delete (other replace order) left read/write" "$(tok_obj 'doppler_service_token.inngest' '"create","delete"' 'read/write')"
expect_access_abort "T1ae: boot token create with after absent (fail closed)" "$(rc_obj 'doppler_service_token.inngest' '"create"')" "got=<absent>"
expect_access_abort "T1af: boot token create with after.access absent (fail closed)" '{"address":"doppler_service_token.inngest","change":{"actions":["create"],"after":{}}}' "got=<absent>"
expect_token_pass   "T1ag: both tokens compliant (the real first-replace shape)" "${BOOT_OK},${FLIP_OK}"

# T1ah: the token addresses are named ONCE (the `tokens` map). A third address added to a hand-copied list
# elsewhere in the gate would be admitted without being judged; pin that the code names exactly the two.
_tok_code_addrs="$(grep -v '^[[:space:]]*#' "${DIR:?}/lib/inngest-host-replace-gate.sh" | grep -o 'doppler_service_token\.[A-Za-z0-9_]*' | wc -l | tr -d '[:space:]')"
if [[ "$_tok_code_addrs" -eq 2 ]]; then pass
else fail "T1ah: the gate's code names ${_tok_code_addrs} doppler_service_token address occurrences, expected exactly the 2 entries of the tokens map (a copy of an address in another list, e.g. allow[], would admit it without judging its access)"; fi

# --- Test 1r3: the access counter's WIRING, the twin of T1r: it must be a member of the
#     plan_gate_assert_numeric call, or an uncomputed counter is the empty string and [[ "" -eq 0 ]] is TRUE. ---
if grep -q 'plan_gate_assert_numeric[^;]*"doppler_token_access_wrong=\${dta}"' <<<"$GATE_CODE_ONE_LINE"; then
  pass
else
  fail "T1r3: doppler_token_access_wrong is not a member of the plan_gate_assert_numeric call (an uncomputed counter would coerce to zero)"
fi

# --- Test 1y (mutation M3): drop the access PASS conjunct in a COPY: the T1s plan (flip created `read`,
#     which the allow-set and doppler_token_touched both admit) must then PASS, proving the access counter
#     is the only thing aborting it. ---
MUT3="$TMP/mut3"; mkdir -p "$MUT3"
cp "${DIR:?}/lib/inngest-host-replace-gate.sh" "${DIR:?}/lib/plan-gate-preamble.sh" "${MUT3:?}/"
sed -i 's/ \&\& "\$dta" -eq 0//' "$MUT3/inngest-host-replace-gate.sh"
if cmp -s "${DIR}/lib/inngest-host-replace-gate.sh" "$MUT3/inngest-host-replace-gate.sh"; then
  fail "T1y: HARNESS ABORT — the mutation did not land (the gate has no '\$dta -eq 0' conjunct)"
else
  write_plan "${BASE_PLAN},$(tok_obj 'doppler_service_token.inngest_flip' '"create"' 'read')"
  if ( source "$MUT3/inngest-host-replace-gate.sh"; inngest_host_replace_gate "$TMP/plan.json" >/dev/null ); then
    pass
  else
    fail "T1y: with the dta conjunct removed the flip-read plan should PASS (proves the access counter is the only thing aborting it)"
  fi
fi

# --- Test 1z (mutation M5): swap the expected access per address in a COPY: the compliant first-replace
#     plan (T1d: boot read, flip read/write) must then ABORT, proving the mapping is graded and not
#     merely the presence of an `access` key. ---
MUT4="$TMP/mut4"; mkdir -p "$MUT4"
cp "${DIR:?}/lib/inngest-host-replace-gate.sh" "${DIR:?}/lib/plan-gate-preamble.sh" "${MUT4:?}/"
sed -i -e 's|\(doppler_service_token\.inngest"\): "read"|\1: "read/write"|' -e 's|\(doppler_service_token\.inngest_flip"\): "read/write"|\1: "read"|' "$MUT4/inngest-host-replace-gate.sh"
if cmp -s "${DIR}/lib/inngest-host-replace-gate.sh" "$MUT4/inngest-host-replace-gate.sh"; then
  fail "T1z: HARNESS ABORT — the mutation did not land (the gate has no per-address access map to swap)"
else
  write_plan "${SERVER_REPLACE},${NET_REPLACE},${VA_REPLACE},${TOKEN_REPLACE},${FLIP_CREATE}"
  if ( source "$MUT4/inngest-host-replace-gate.sh"; inngest_host_replace_gate "$TMP/plan.json" >/dev/null ); then
    fail "T1z: with the per-address access mapping swapped the compliant T1d plan must ABORT (the mapping is what is graded)"
  else
    pass
  fi
fi

# --- Test 2: FAIL — Redis AOF volume destroyed (the preservation invariant) ---
VOL_DELETE="$(rc_obj 'hcloud_volume.inngest_redis' '"delete","create"')"
write_plan "${SERVER_REPLACE},${NET_REPLACE},${VA_REPLACE},${VOL_DELETE}"
if inngest_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T2: a Redis AOF volume destroy must ABORT (rc=1)"
else
  pass
fi

# --- Test 2b: FAIL — the ADR-142 ADDITIVE target volume destroyed (#6894). The TWIN of T2.
#     `luks_volume_destroyed` is a separate counter from `redis_volume_destroyed` on purpose:
#     the additive volume is admitted to the allow-set for CREATE (the recovery route), so the
#     out-of-scope counter cannot see a destroy at that address and would report 0. Without
#     this arm the twin backstop is ungraded, and an edit deleting it leaves the suite green. ---
LUKS_VOL_DELETE="$(rc_obj 'hcloud_volume.inngest_redis_luks' '"delete","create"')"
write_plan "${SERVER_REPLACE},${NET_REPLACE},${VA_REPLACE},${LUKS_VOL_DELETE}"
if inngest_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T2b: an ADR-142 additive-target volume destroy must ABORT (rc=1)"
else
  pass
fi

# --- Test 2c: PASS — the additive target volume CREATED (the admitted recovery shape), together
#     with its attachment replacing. Proves the admission is real and not merely absent-from-plan:
#     if the allow-set entry were dropped this plan would abort `out_of_scope`, and if the twin
#     backstop over-matched (counting create as well as delete) it would abort here too. ---
LUKS_VOL_CREATE="$(rc_obj 'hcloud_volume.inngest_redis_luks' '"create"')"
write_plan "${SERVER_REPLACE},${NET_REPLACE},${VA_REPLACE},${LUKS_VOL_CREATE}"
if inngest_host_replace_gate "$TMP/plan.json" >/dev/null; then
  pass
else
  fail "T2c: additive-target create + attachment replace must PASS (rc=0) — the admitted recovery shape"
fi

# --- Test 3: FAIL — an out-of-scope resource change (a stray web-1 update) ---
WEB1_UPDATE="$(rc_obj 'hcloud_server.web[\"web-1\"]' '"update"')"
write_plan "${SERVER_REPLACE},${NET_REPLACE},${VA_REPLACE},${WEB1_UPDATE}"
if inngest_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T3: an out-of-scope change must ABORT (rc=1)"
else
  pass
fi

# --- Test 4: FAIL — no-op plan (server not actually replaced) ---
SERVER_NOOP="$(rc_obj 'hcloud_server.inngest' '"no-op"')"
write_plan "${SERVER_NOOP}"
if inngest_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T4: a no-op plan (no replace) must ABORT (rc=1)"
else
  pass
fi

# --- Test 5: FAIL — server only updated in-place, not replaced ---
SERVER_UPDATE="$(rc_obj 'hcloud_server.inngest' '"update"')"
write_plan "${SERVER_UPDATE}"
if inngest_host_replace_gate "$TMP/plan.json" >/dev/null; then
  fail "T5: an in-place server update (no delete+create) must ABORT (rc=1)"
else
  pass
fi

# --- Test 6: FAIL — missing plan file (fail loud, never silent pass) ---
if inngest_host_replace_gate "$TMP/does-not-exist.json" >/dev/null; then
  fail "T6: a missing plan JSON must ABORT (rc=1)"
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
# A4 is the arm that nothing in test-plan-gate-preamble.sh can replace: it proves THIS
# gate CALLS the preamble. Neutering the call must leave the plan REJECTED (so the
# retrofit never opened a door) while the preamble-distinctive signature DISAPPEARS (so
# the rejection was really the preamble's).
#
# THE ANCHOR IS NOT THE GATE NAME. Every abort this gate emits — including its own
# pre-existing ones — is prefixed with the gate name, so a name anchor cannot tell a
# preamble abort from a gate abort and the arm would be a redness detector, not a
# binding. `unclassifiable plan entry` is text only the preamble can produce.
#
# A3 (the happy plan still PASSES) is NOT duplicated here: this suite's existing PASS
# arms already are it, and an always-aborting gate would redden them.
_PG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GATE="${_PG_DIR}/lib/inngest-host-replace-gate.sh"
PREAMBLE="${_PG_DIR}/lib/plan-gate-preamble.sh"
# shellcheck source=tests/scripts/lib/gate-suite-harness.sh
source "${_PG_DIR}/lib/gate-suite-harness.sh"


# The harness's own wrappers self-test here. gate_check() and gate_mutate_layered() are defined in
# gate-suite-harness.sh, not in this file, so this suite's local instrument self-test never drove
# them: a bare `pass "$name"` in gate_check left six suites totalling 280 assertions green on ONE
# edit. Placed after GATE/PREAMBLE are set, because gate_mutate_layered reads both.
gate_harness_selftest || true

mk_plan "$TMP/pg-d5.json" "[$(rc_empty_actions 'hcloud_volume.workspaces' 'hcloud_volume')]"
mk_plan "$TMP/pg-d6.json" "[$(rc_scalar_change 'hcloud_volume.workspaces' 'hcloud_volume')]"

gate_check "A1 (D5): an EMPTY actions array hiding a destroy => fail-closed ABORT" \
  inngest_host_replace_gate 1 "unclassifiable plan entry" "$TMP/pg-d5.json"
gate_check "A1 (D5): the ABORT is the preamble's and names this gate" \
  inngest_host_replace_gate 1 "inngest_host_replace_gate: ABORT — unclassifiable" "$TMP/pg-d5.json"
gate_check "A2 (D6): a SCALAR .change => fail-closed ABORT" \
  inngest_host_replace_gate 1 "unclassifiable plan entry" "$TMP/pg-d6.json"
gate_check "A2 (D6): the ABORT names the offending address" \
  inngest_host_replace_gate 1 "hcloud_volume.workspaces" "$TMP/pg-d6.json"

gate_mutate_layered "A4: classifiability call (invoked, not merely sourced)" \
  's/^  plan_gate_assert_classifiable .*/  :/' \
  "unclassifiable plan entry" "plan is NOT the exact scoped" \
  inngest_host_replace_gate "$TMP/pg-d5.json"


# ── #6894 CTO ruling (Option C): PER-ADDRESS PERMITTED ACTIONS ────────────────────
# Allow-set membership said an address may APPEAR; nothing said what it may DO. RED-FIRST, measured
# on the gate as it stood before these counters: a server replace plus an UPDATE (resize) of the
# live AOF volume printed `inngest_host_replace_gate: PASS` (rc=0) — an update is neither a delete
# nor outside the allow-set. Every row below asserts the specific `reason=` token.
rp() { mk_plan "$TMP/plan.json" "[$(IFS=,; printf '%s' "$*")]"; }
RCHK() { gate_check "$1" inngest_host_replace_gate "$2" "$3" "$TMP/plan.json"; }
BASE_REPLACE="${SERVER_REPLACE},${NET_REPLACE},${VA_REPLACE}"

rp "$BASE_REPLACE" "$(rc_obj 'hcloud_volume.inngest_redis' '"update"')"
RCHK "C1 (the reproduction): server replace + live AOF volume UPDATE => ABORT redis_volume_touched" 1 "reason=redis_volume_touched "
rp "$BASE_REPLACE" "$(rc_obj 'hcloud_volume.inngest_redis' '"create"')"
RCHK "C2: the retired AOF volume bare CREATE (no recovery route exists since #8285) => ABORT redis_volume_touched" 1 "reason=redis_volume_touched "
rp "$BASE_REPLACE" '{"address":"hcloud_volume.inngest_redis","change":{"actions":["create"],"before":{"id":"1"}}}'
RCHK "C2b: a CREATE whose before is a live object => ABORT redis_volume_touched (only an absent volume may be created)" 1 "reason=redis_volume_touched "
rp "$BASE_REPLACE" "$(rc_obj 'hcloud_volume.inngest_redis' '"delete","create"')"
RCHK "C2c: live AOF volume REPLACE => ABORT (a re-create is a destroy)" 1 "reason="
rp "$BASE_REPLACE" "$(rc_obj 'hcloud_volume.inngest_redis' '"forget"')"
RCHK "C3: live AOF volume FORGET => ABORT redis_volume_destroyed" 1 "reason=redis_volume_destroyed "
rp "$BASE_REPLACE" "$(rc_obj 'hcloud_volume.inngest_redis' '"no-op"')"
RCHK "C4 (must-PASS): live AOF volume present as an explicit no-op => PASS" 0 "inngest_host_replace_gate: PASS"

rp "$BASE_REPLACE" "$(rc_obj 'hcloud_volume.inngest_redis_luks' '"update"')"
RCHK "C5: additive LUKS volume UPDATE => ABORT luks_volume_touched" 1 "reason=luks_volume_touched "
rp "$BASE_REPLACE" "$(rc_obj 'hcloud_volume.inngest_redis_luks' '"forget"')"
RCHK "C6: additive LUKS volume FORGET => ABORT luks_volume_destroyed" 1 "reason=luks_volume_destroyed "
rp "$BASE_REPLACE" "$(rc_obj 'hcloud_volume.inngest_redis_luks' '"no-op"')"
RCHK "C7 (must-PASS): LUKS volume no-op + its attachment replaced (in BASE) => PASS" 0 "inngest_host_replace_gate: PASS"

rp "${SERVER_REPLACE},${NET_REPLACE}" "$(rc_obj 'hcloud_volume_attachment.inngest_redis' '"update"')"
RCHK "C8: the RETIRED plaintext attachment UPDATE => ABORT inngest_out_of_scope_changes (outside the allow-set)" 1 "reason=inngest_out_of_scope_changes "
rp "${SERVER_REPLACE},${NET_REPLACE}" "$(rc_obj 'hcloud_volume_attachment.inngest_redis_luks' '"update"')"
RCHK "C9: LUKS attachment bare UPDATE => ABORT attachment_touched" 1 "reason=attachment_touched "
rp "${SERVER_REPLACE},${NET_REPLACE}" "$(rc_obj 'hcloud_volume_attachment.inngest_redis' '"delete"')"
RCHK "C10: the RETIRED plaintext attachment DELETE (the dispatch's job, not this one) => ABORT inngest_out_of_scope_changes" 1 "reason=inngest_out_of_scope_changes "
rp "${SERVER_REPLACE},${NET_REPLACE}" "$(rc_obj 'hcloud_volume_attachment.inngest_redis_luks' '"forget"')"
RCHK "C11: LUKS attachment FORGET => ABORT attachment_touched" 1 "reason=attachment_touched "
rp "${SERVER_REPLACE},${NET_REPLACE}" "$(rc_obj 'hcloud_volume_attachment.inngest_redis_luks' '"create","delete"')"
RCHK "C12 (must-PASS): create-before-destroy LUKS attachment replace => PASS" 0 "inngest_host_replace_gate: PASS"
rp "${BASE_REPLACE}" "$(rc_obj 'hcloud_volume.inngest_redis' '"delete"')"
RCHK "C12b: the RETIRED volume DELETE riding a host replace => ABORT redis_volume_destroyed" 1 "reason=redis_volume_destroyed "

rp "$BASE_REPLACE" "$(rc_obj 'random_password.inngest_redis_luks' '"no-op"')"
RCHK "C13: random_password.inngest_redis_luks present as no-op => ABORT luks_passphrase_in_graph" 1 "reason=luks_passphrase_in_graph "
rp "$BASE_REPLACE" "$(rc_obj 'doppler_secret.inngest_redis_luks_key' '"no-op"')"
RCHK "C14: doppler_secret.inngest_redis_luks_key present as no-op => ABORT luks_passphrase_in_graph" 1 "reason=luks_passphrase_in_graph "

# SUBSTRING: `hcloud_volume.inngest_redis` is a prefix of `hcloud_volume.inngest_redis_luks`, and that
# of `…_luks_staging`. T1c pins exact equality for the token address only; this pins it for volumes.
rp "$BASE_REPLACE" "$(rc_obj 'hcloud_volume.inngest_redis_luks_staging' '"create"')"
RCHK "C15: a prefix-sharing volume address => ABORT inngest_out_of_scope_changes" 1 "reason=inngest_out_of_scope_changes "

# ── #8754: the replacement server must be BORN bound to hcloud_firewall.inngest ─────────
# firewall_ids is Optional+Computed, so a config that drops it plans no firewall change at all; the
# create's `.change.after.firewall_ids` is the one place a replace plan shows the binding. Fail
# closed when the firewall's id cannot be read from its own plan entry.
NET_VA="${NET_REPLACE},${VA_REPLACE}"
rp "$(srv_replace '{"firewall_ids":[]}')" "$FW_NOOP" "$NET_VA"
RCHK "F1: server create with firewall_ids=[] => ABORT firewall_not_bound" 1 "reason=firewall_not_bound "
rp "$(srv_replace '{"firewall_ids":[99]}')" "$FW_NOOP" "$NET_VA"
RCHK "F2: server create bound to ANOTHER firewall id => ABORT firewall_not_bound" 1 "reason=firewall_not_bound "
rp "$(srv_replace '{}')" "$FW_NOOP" "$NET_VA"
RCHK "F3: server create with firewall_ids absent => ABORT firewall_not_bound" 1 "reason=firewall_not_bound "
rp "$(srv_replace "{\"firewall_ids\":[${FW_ID},99]}")" "$FW_NOOP" "$NET_VA"
RCHK "F4: server create bound to the firewall AND another => ABORT firewall_not_bound" 1 "reason=firewall_not_bound "
rp "$(srv_replace "{\"firewall_ids\":[${FW_ID}]}")" "$NET_VA"
RCHK "F5: hcloud_firewall.inngest absent from the plan (id unreadable) => fail-closed ABORT firewall_not_bound" 1 "reason=firewall_not_bound "
rp "$(srv_replace "{\"firewall_ids\":[${FW_ID}]}")" '{"address":"hcloud_firewall.inngest","change":{"actions":["no-op"],"before":{},"after":{}}}' "$NET_VA"
RCHK "F6: the firewall's id unknown in its plan entry => fail-closed ABORT firewall_not_bound" 1 "reason=firewall_not_bound "
rp "$(srv_replace "{\"firewall_ids\":[${FW_ID}]}")" "{\"address\":\"hcloud_firewall.inngest\",\"change\":{\"actions\":[\"no-op\"],\"before\":{\"id\":\"${FW_ID}\"},\"after\":null}}" "$NET_VA"
RCHK "F7 (must-PASS): firewall id read from .before when .after is null => PASS" 0 "inngest_host_replace_gate: PASS"

# EMPTY-EVALUATING COUNTER (Guard 3's row, carried over). Built on the C1 input, where
# redis_volume_touched is the SOLE catcher: emptied, and without plan_gate_assert_numeric,
# [[ "" -eq 0 ]] is TRUE and the gate would PASS the resize again.
rp "$BASE_REPLACE" "$(rc_obj 'hcloud_volume.inngest_redis' '"update"')"
awk -v n="jq -r '.redis_volume_touched'" '{ if (index($0, n)) sub(n, "jq -r '"'"'empty'"'"'"); print }' "$GATE" > "$TMP/mutated-numeric.sh"
if cmp -s "$TMP/mutated-numeric.sh" "$GATE"; then
  fail "C16: the empty-counter mutation matched NOTHING in the gate; the extraction shape drifted"
else
  _rc=0; _out="$(bash -c "source '$PREAMBLE'; source '$TMP/mutated-numeric.sh'; inngest_host_replace_gate '$TMP/plan.json'" 2>&1)" || _rc=$?
  if [[ "$_rc" -eq 1 && "$_out" == *"counter parse failed"* && "$_out" == *"redis_volume_touched=''"* ]]; then
    pass
  else
    fail "C16: an empty counter must ABORT naming it, not satisfy every threshold (rc=${_rc}): ${_out}"
  fi
fi

# ── #9879 / AC3: the SANCTIONED host replace still passes once the LUKS volume is delete-protected ─────
# The sole-copy protection pins the volume (prevent_destroy + delete_protection) and deliberately leaves the
# ATTACHMENT unpinned, because a host replace replaces the attachment (detach, then attach to the new server).
# This pair replays that exact shape, with the entry detail a real `terraform show -json` carries (before/after
# objects with ids, as the projection of a real plan keeps only address + action list; every id here is a
# SYNTHESIZED placeholder, no captured plan, no secret):
#   server        delete+create   (the replace; after.firewall_ids bound to the deny-all firewall)
#   network       delete+create   (id-referencing dependent)
#   attachment    delete+create   (the pair member the pin must NOT block)
#   LUKS volume   no-op           (preserved; the pin's target)
# The first row is the PASS counterpart; the second is the PRE-APPLY counterpart: the same plan with the volume
# `update` (what a plan run BEFORE the merge-apply of delete_protection shows) aborts luks_volume_touched, so the
# runbook ordering "merge-apply first, replace after" is a tested fact and not an assertion in prose.
LUKS_VOL_NOOP_ENTRY() { printf '{"address":"hcloud_volume.inngest_redis_luks","change":{"actions":["%s"],"before":{"id":"7000001","delete_protection":%s},"after":{"id":"7000001","delete_protection":true}}}' "$1" "$2"; }
LUKS_ATT_REPLACE_ENTRY='{"address":"hcloud_volume_attachment.inngest_redis_luks","change":{"actions":["delete","create"],"before":{"id":"7000001","volume_id":7000001,"server_id":7000002},"after":{"volume_id":7000001}}}'
rp "$(srv_replace "{\"firewall_ids\":[${FW_ID}]}")" "$FW_NOOP" "$NET_REPLACE" "$LUKS_ATT_REPLACE_ENTRY" "$(LUKS_VOL_NOOP_ENTRY no-op true)"
RCHK "AC3a (must-PASS): host replace = server + attachment delete+create, protected LUKS volume no-op => PASS" 0 "inngest_host_replace_gate: PASS"
rp "$(srv_replace "{\"firewall_ids\":[${FW_ID}]}")" "$FW_NOOP" "$NET_REPLACE" "$LUKS_ATT_REPLACE_ENTRY" "$(LUKS_VOL_NOOP_ENTRY update false)"
RCHK "AC3b (pre-apply): the same plan with the LUKS volume UPDATE (delete_protection not yet applied) => ABORT luks_volume_touched" 1 "reason=luks_volume_touched "

# ── #10136: the Inngest link TLS material stays OUT of the host-replace closure ─────────────────────
# tls_private_key.inngest_link / tls_self_signed_cert.inngest_link and the doppler_secret.inngest_tls_*
# copies are created by the per-merge apply (inngest-tls.tf), never by this dispatch. If a templatefile
# variable in inngest-host.tf ever referenced one, a cert change would force-replace the scheduler host
# and the replace plan would carry the resources; this gate must then ABORT as an out-of-scope change
# (none of these addresses is in its allow-set). The prevent_destroy on the key and cert is the second
# line; this row is the first.
rp "$BASE_REPLACE" "$(rc_obj 'tls_self_signed_cert.inngest_link' '"create"')"
RCHK "T1 (#10136): a tls_self_signed_cert create riding a host replace => ABORT inngest_out_of_scope_changes" 1 "reason=inngest_out_of_scope_changes "
rp "$BASE_REPLACE" "$(rc_obj 'tls_private_key.inngest_link' '"create"')"
RCHK "T2 (#10136): a tls_private_key create riding a host replace => ABORT inngest_out_of_scope_changes" 1 "reason=inngest_out_of_scope_changes "
rp "$BASE_REPLACE" "$(rc_obj 'tls_self_signed_cert.inngest_link' '"delete","create"')"
RCHK "T3 (#10136): a tls_self_signed_cert REPLACE (cert drift) riding a host replace => ABORT" 1 "reason=inngest_out_of_scope_changes "
rp "$BASE_REPLACE" "$(rc_obj 'doppler_secret.inngest_tls_key' '"update"')"
RCHK "T4 (#10136): a doppler_secret.inngest_tls_key update riding a host replace => ABORT inngest_out_of_scope_changes" 1 "reason=inngest_out_of_scope_changes "
rp "$BASE_REPLACE" "$(rc_obj 'tls_self_signed_cert.inngest_link' '"no-op"')"
RCHK "T5 (must-PASS): the cert present as an explicit no-op (already applied by the merge apply) => PASS" 0 "inngest_host_replace_gate: PASS"

# Mutation proof (the matrix row for T1-T4): admit the tls_ prefix into the gate's allow-set on a COPY and
# the create must stop aborting. A row that stays RED here would be redness unrelated to the allow-set.
rp "$BASE_REPLACE" "$(rc_obj 'tls_self_signed_cert.inngest_link' '"create"')"
awk '{ print } /"hcloud_server_network.inngest",/ && !d { print "        \"tls_self_signed_cert.inngest_link\","; d=1 }' "$GATE" > "$TMP/mutated-tls-allow.sh"
if cmp -s "$TMP/mutated-tls-allow.sh" "$GATE"; then
  fail "T6: the allow-set mutation matched NOTHING in the gate; the allow-set shape drifted"
else
  _rc=0; _out="$(bash -c "source '$PREAMBLE'; source '$TMP/mutated-tls-allow.sh'; inngest_host_replace_gate '$TMP/plan.json'" 2>&1)" || _rc=$?
  if [[ "$_rc" -eq 0 && "$_out" == *"inngest_host_replace_gate: PASS"* ]]; then
    pass
  else
    fail "T6: with the cert admitted into the allow-set the create must stop aborting (rc=${_rc}): ${_out}"
  fi
fi


# ── GUARD 4 (#10544): inngest_replace_identity — the id-pin ──────────────────────────────────────
# A destroy proceeds only when the dispatch pin, the live Hetzner server and the plan's before.id name the
# same single soleur-inngest server. Every ABORT row asserts the TAG (`::error::[id-pin-mismatch]`,
# `[id-pin-missing]` or `[id-pin-unreadable]`), that the refusal says no destroy has happened, and that it never prints a
# ready-to-paste dispatch command. Fixtures are synthesized. The hcloud_server.inngest label is
# app=soleur-web-platform (inngest-host.tf): it carries NO `role` label.
mk_live() { # <file> <id-json> [name] [app-label]
  printf '{"servers":[{"id":%s,"name":"%s","labels":{"app":"%s"}}]}' "$2" "${3:-soleur-inngest}" "${4:-soleur-web-platform}" > "$1"
}
LIVE_ONE="$TMP/live-one.json";  mk_live "$LIVE_ONE" 123
LIVE_124="$TMP/live-124.json";  mk_live "$LIVE_124" 124
LIVE_NONE="$TMP/live-none.json"; printf '{"servers":[]}' > "$LIVE_NONE"
LIVE_TWO="$TMP/live-two.json"
printf '{"servers":[{"id":123,"name":"soleur-inngest","labels":{"app":"soleur-web-platform"}},{"id":125,"name":"soleur-inngest","labels":{"app":"soleur-web-platform"}}]}' > "$LIVE_TWO"

# id_row_holds <want_rc> <tag> <cmd...>: the row's assertion, quiet; returns 0 when the row holds.
id_row_holds() {
  local want_rc="$1" needle="$2"; shift 2
  local out rc=0
  out="$("$@" 2>&1)" || rc=$?
  [[ "$rc" -eq "$want_rc" ]] || return 1
  if [[ "$want_rc" -ne 0 ]]; then
    [[ "$out" == "::error::[${needle}] "* ]] || return 1
    [[ "$out" == *"NO DESTROY HAS HAPPENED"* ]] || return 1
    [[ "$out" != *"gh workflow run"* && "$out" != *"expected_inngest_server_id="* ]] || return 1
  fi
  return 0
}
# IDROW <label> <want_rc> <tag, or "-" for a pass> <pin> <doc> <before>
IDROW() {
  local label="$1" want="$2" tag="$3"; shift 3
  if id_row_holds "$want" "$tag" inngest_replace_identity "$@"; then pass "$label"
  else fail "$label (want rc=${want} tag=${tag}): $(inngest_replace_identity "$@" 2>&1 | head -c 600)"; fi
}

IDROW "G4-1 (must-PASS): pin = live = before.id = 123 => PASS"                      0 - 123 "$LIVE_ONE" 123
IDROW "G4-2: the PIN differs by one digit (124 vs live 123, before 123) => id-pin-mismatch" 1 id-pin-mismatch 124 "$LIVE_ONE" 123
IDROW "G4-3: before.id differs (pin 123, live 123, before 124) => id-pin-mismatch"  1 id-pin-mismatch 123 "$LIVE_ONE" 124
IDROW "G4-4: the LIVE id differs (pin 123, live 124, before 123) => id-pin-mismatch" 1 id-pin-mismatch 123 "$LIVE_124" 123
IDROW "G4-5: two live servers named soleur-inngest => id-pin-mismatch"              1 id-pin-mismatch 123 "$LIVE_TWO" 123
IDROW "G4-6: zero live servers with a numeric pin => id-pin-mismatch"               1 id-pin-mismatch 123 "$LIVE_NONE" 123
IDROW "G4-7: the literal none is REFUSED (F2: an absent host is the birth path, not a replace) => id-pin-missing" 1 id-pin-missing none "$LIVE_NONE" none
IDROW "G4-8: none with ONE live server => id-pin-missing" 1 id-pin-missing none "$LIVE_ONE" none
IDROW "G4-8b: bare create with a numeric pin and one live server (before none) => id-pin-mismatch" 1 id-pin-mismatch 123 "$LIVE_ONE" none
IDROW "G4-9: pin none but the plan carries a before (state holds the host), zero live => id-pin-missing" 1 id-pin-missing none "$LIVE_NONE" 123
_o="$(inngest_replace_identity none "$LIVE_NONE" none 2>&1)" || true
if [[ "$_o" == *"apply_target=inngest-host"* ]]; then pass; else fail "G4-9b: the none refusal names the birth path: $_o"; fi
IDROW "G4-10: an EMPTY pin => id-pin-missing"                                      1 id-pin-missing "" "$LIVE_ONE" 123
IDROW "G4-11a: a pin with a leading space is REFUSED (strict) => id-pin-missing"   1 id-pin-missing " 123" "$LIVE_ONE" 123
IDROW "G4-11b: a pin with a trailing space is REFUSED (strict) => id-pin-missing"  1 id-pin-missing "123 " "$LIVE_ONE" 123
IDROW "G4-11c: a pin with a trailing newline is REFUSED (strict) => id-pin-missing" 1 id-pin-missing $'123\n' "$LIVE_ONE" 123
IDROW "G4-11d: the literal none with trailing whitespace is REFUSED => id-pin-missing" 1 id-pin-missing "none " "$LIVE_NONE" none
IDROW "G4-11e: NONE (wrong case) is REFUSED => id-pin-missing"                     1 id-pin-missing NONE "$LIVE_NONE" none
IDROW "G4-11f (both ways): the same pin without whitespace PASSES"                 0 - 123 "$LIVE_ONE" 123
IDROW "G4-12: a leading-zero pin is REFUSED => id-pin-missing"                     1 id-pin-missing 0123 "$LIVE_ONE" 123
IDROW "G4-12b: a 13-digit pin is REFUSED => id-pin-missing"                        1 id-pin-missing 1234567890123 "$LIVE_ONE" 123
IDROW "G4-12c: a zero pin is REFUSED => id-pin-missing"                            1 id-pin-missing 0 "$LIVE_ONE" 0

# A non-numeric live id is printed as <non-numeric>, never as the raw string.
LIVE_NN="$TMP/live-nn.json"; mk_live "$LIVE_NN" '"12a;Z9Z"'
IDROW "G4-13: a non-numeric live id => id-pin-mismatch" 1 id-pin-mismatch 123 "$LIVE_NN" 123
_o="$(inngest_replace_identity 123 "$LIVE_NN" 123 2>&1)" || true
if [[ "$_o" == *"<non-numeric>"* && "$_o" != *"12a"* && "$_o" != *"Z9Z"* ]]; then pass; else fail "G4-13b: a non-numeric live id must print as <non-numeric> and never as the raw string: $_o"; fi
LIVE_STR="$TMP/live-str.json"; mk_live "$LIVE_STR" '"123"'
IDROW "G4-13c: a STRING live id \"123\" (not a JSON number) => id-pin-mismatch" 1 id-pin-mismatch 123 "$LIVE_STR" 123
_o="$(inngest_replace_identity 123 "$LIVE_ONE" 12x4 2>&1)" || true
if [[ "$_o" == *"before.id=<non-numeric>"* && "$_o" != *"12x4"* ]]; then pass; else fail "G4-13d: a non-numeric before.id must print as <non-numeric>: $_o"; fi

LIVE_NAME="$TMP/live-name.json"; mk_live "$LIVE_NAME" 123 soleur-inngest-old
IDROW "G4-14: the live server's NAME is not exactly soleur-inngest => id-pin-mismatch" 1 id-pin-mismatch 123 "$LIVE_NAME" 123
LIVE_ROLE="$TMP/live-role.json"; mk_live "$LIVE_ROLE" 123 soleur-inngest other-app
IDROW "G4-15: the live server's app label differs => id-pin-mismatch"              1 id-pin-mismatch 123 "$LIVE_ROLE" 123
printf '{"servers":[{"id":123,"name":"soleur-inngest"}]}' > "$TMP/live-nolabel.json"
IDROW "G4-15b: the live server carries NO labels => id-pin-mismatch"               1 id-pin-mismatch 123 "$TMP/live-nolabel.json" 123
IDROW "G4-16a: a MISSING document => id-pin-unreadable (unreadable is not zero servers)" 1 id-pin-unreadable 123 "$TMP/does-not-exist.json" 123
printf 'not json' > "$TMP/live-junk.json"
IDROW "G4-16b: an unparseable document => id-pin-unreadable"                       1 id-pin-unreadable 123 "$TMP/live-junk.json" 123
printf '{"error":{"code":"unauthorized"}}' > "$TMP/live-err.json"
IDROW "G4-16c: an API error body (no .servers array) => id-pin-unreadable"         1 id-pin-unreadable 123 "$TMP/live-err.json" 123
printf '{"servers":null}' > "$TMP/live-null.json"
IDROW "G4-16d: .servers null (not an array) is not zero servers => id-pin-unreadable" 1 id-pin-unreadable 123 "$TMP/live-null.json" 123
IDROW "G4-16e: an empty document argument => id-pin-unreadable"                    1 id-pin-unreadable 123 "" 123

# ── The plan-side leg (inngest_replace_before_id): ONE reader for the id-pin and the rehearsal report ──
BID() { # <label> <plan-json> <want>
  printf '%s' "$2" > "$TMP/bid.json"
  local got; got="$(inngest_replace_before_id "$TMP/bid.json")"
  if [[ "$got" == "$3" ]]; then pass "$1"; else fail "$1: want '$3' got '$got'"; fi
}
_NET='{"address":"hcloud_server_network.inngest","change":{"actions":["delete","create"],"before":{"id":"777-net"}}}'
_ATT='{"address":"hcloud_volume_attachment.inngest_redis_luks","change":{"actions":["delete","create"],"before":{"id":555}}}'
BID "G4-22a: the real three-entry replace plan reads the SERVER's before.id" "{\"resource_changes\":[${_NET},{\"address\":\"hcloud_server.inngest\",\"change\":{\"actions\":[\"delete\",\"create\"],\"before\":{\"id\":123},\"after\":{\"id\":null}}},${_ATT}]}" 123
BID "G4-22b: before.id, never after.id" '{"resource_changes":[{"address":"hcloud_server.inngest","change":{"before":{"id":123},"after":{"id":456}}}]}' 123
BID "G4-22c: a bare create (before null) reads none" '{"resource_changes":[{"address":"hcloud_server.inngest","change":{"actions":["create"],"before":null,"after":{"id":456}}}]}' none
BID "G4-22d: no hcloud_server.inngest entry reads none (another address's before.id is never borrowed)" "{\"resource_changes\":[${_ATT}]}" none
BID "G4-22e: a non-numeric before.id prints <non-numeric>, never the raw string" '{"resource_changes":[{"address":"hcloud_server.inngest","change":{"before":{"id":"12;x"}}}]}' '<non-numeric>'
BID "G4-22f: an unparseable plan reads <unreadable>" 'not json' '<unreadable>'
_got="$(inngest_replace_before_id "$TMP/does-not-exist.json")"
if [[ "$_got" == "<unreadable>" ]]; then pass "G4-22g: a missing plan reads <unreadable>"; else fail "G4-22g: got $_got"; fi
IDROW "G4-22h: an <unreadable> before.id never matches a pin => id-pin-mismatch" 1 id-pin-mismatch 123 "$LIVE_ONE" "<unreadable>"

# ── The apply-time recheck (inngest_replace_recheck): id, name and app label must not move ─────────
RCROW() { # <label> <want_rc> <tag|-> <was> <now>
  local label="$1" want="$2" tag="$3"; shift 3
  if id_row_holds "$want" "$tag" inngest_replace_recheck "$@"; then pass "$label"
  else fail "$label (want rc=${want} tag=${tag}): $(inngest_replace_recheck "$@" 2>&1 | head -c 400)"; fi
}
RCROW "G4-21a (must-PASS): the same live server at plan and apply => PASS" 0 - "$LIVE_ONE" "$LIVE_ONE"
RCROW "G4-21b: the id moved between plan and apply => id-pin-mismatch" 1 id-pin-mismatch "$LIVE_ONE" "$LIVE_124"
RCROW "G4-21c: the same id was RENAMED between plan and apply => id-pin-mismatch" 1 id-pin-mismatch "$LIVE_ONE" "$LIVE_NAME"
RCROW "G4-21d: the same id was RELABELLED between plan and apply => id-pin-mismatch" 1 id-pin-mismatch "$LIVE_ONE" "$LIVE_ROLE"
RCROW "G4-21e: a second server appeared => id-pin-mismatch" 1 id-pin-mismatch "$LIVE_ONE" "$LIVE_TWO"
RCROW "G4-21f: the apply-time read is unreadable => id-pin-unreadable" 1 id-pin-unreadable "$LIVE_ONE" "$TMP/live-err.json"
RCROW "G4-21g: the apply-time read is missing => id-pin-unreadable" 1 id-pin-unreadable "$LIVE_ONE" "$TMP/does-not-exist.json"

# ── The live read (inngest_replace_fetch_servers): the injectable seam and the curl argv form ─────────
_IRI_REAL_FETCH="$(declare -f _inngest_servers_fetch)"
export HCLOUD_TOKEN="synthetic-token-123"
# shellcheck disable=SC2329 # invoked by inngest_replace_fetch_servers, which resolves it at call time
_inngest_servers_fetch() { printf '{"servers":[]}'; }
_rc=0; inngest_replace_fetch_servers "$TMP/fetched.json" >/dev/null 2>&1 || _rc=$?
if [[ "$_rc" -eq 0 && "$(cat "$TMP/fetched.json")" == '{"servers":[]}' ]]; then pass; else fail "G4-17a: a stubbed transport must write its body to the file and return 0 (rc=${_rc})"; fi
# shellcheck disable=SC2329 # invoked indirectly
_inngest_servers_fetch() { printf 'partial'; return 22; }
printf '{"servers":[{"id":999}]}' > "$TMP/fetched2.json"  # a STALE body from an earlier read must not survive a failed one
_rc=0; _o="$(inngest_replace_fetch_servers "$TMP/fetched2.json" 2>&1)" || _rc=$?
if [[ "$_rc" -eq 1 && "$_o" == "::error::[id-pin-unreadable] "* && "$_o" == *"UNREADABLE"* && ! -e "$TMP/fetched2.json" ]]; then pass; else fail "G4-17b: a failing transport must refuse and remove the file (rc=${_rc}): $_o"; fi
# shellcheck disable=SC2329 # invoked indirectly
_inngest_servers_fetch() { echo called > "$TMP/transport-called"; printf '{"servers":[]}'; }
printf '{"servers":[{"id":999}]}' > "$TMP/fetched3.json"  # a stale body must not survive a refused read
_rc=0; _o="$(HCLOUD_TOKEN="" inngest_replace_fetch_servers "$TMP/fetched3.json" 2>&1)" || _rc=$?
if [[ "$_rc" -eq 1 && ! -e "$TMP/transport-called" && ! -e "$TMP/fetched3.json" && "$_o" == *"[id-pin-unreadable]"* ]]; then pass; else fail "G4-17c: an empty HCLOUD_TOKEN must refuse with ZERO transport calls (rc=${_rc})"; fi
_rc=0; HCLOUD_TOKEN=$'abc\nheader = "X: y"' inngest_replace_fetch_servers "$TMP/fetched4.json" >/dev/null 2>&1 || _rc=$?
if [[ "$_rc" -eq 1 && ! -e "$TMP/transport-called" ]]; then pass; else fail "G4-17d: a token that could inject a curl config line must refuse with ZERO transport calls (rc=${_rc})"; fi
_rc=0; _o="$(inngest_replace_fetch_servers "" 2>&1)" || _rc=$?
if [[ "$_rc" -eq 1 && "$_o" == *"[id-pin-unreadable]"* ]]; then pass; else fail "G4-17e: no output path must refuse (rc=${_rc})"; fi
eval "$_IRI_REAL_FETCH"

# The real transport against a curl shim on PATH (the stock-preflight suite's seam): the argv is exactly
# `--disable --noproxy '*' -sS --fail-with-body --max-time 20 --config - <url>`, the bearer arrives on STDIN
# (never on argv), and the URL is the exact-name query.
mkdir -p "$TMP/shim"
cat > "$TMP/shim/curl" <<SHIM
#!/usr/bin/env bash
printf '%s\n' "\$@" > "$TMP/curl-argv.log"
cat > "$TMP/curl-stdin.log"
printf '{"servers":[{"id":123,"name":"soleur-inngest","labels":{"app":"soleur-web-platform"}}]}'
SHIM
chmod +x "$TMP/shim/curl"
_rc=0; PATH="$TMP/shim:$PATH" inngest_replace_fetch_servers "$TMP/fetched5.json" >/dev/null 2>&1 || _rc=$?
_argv="$(tr '\n' ' ' < "$TMP/curl-argv.log" 2>/dev/null)"
if [[ "$_rc" -eq 0 && "$_argv" == "--disable --noproxy * -sS --fail-with-body --max-time 20 --config - https://api.hetzner.cloud/v1/servers?name=soleur-inngest " ]]; then pass; else fail "G4-18a: curl argv form drifted (rc=${_rc}): ${_argv}"; fi
if [[ "$_argv" != *synthetic-token-123* && "$(cat "$TMP/curl-stdin.log")" == 'header = "Authorization: Bearer synthetic-token-123"' ]]; then pass; else fail "G4-18b: the bearer must ride curl's stdin config and never its argv"; fi
IDROW "G4-18c (end to end): the shimmed live read feeds the identity check => PASS" 0 - 123 "$TMP/fetched5.json" 123
unset HCLOUD_TOKEN

# ── The rehearsal report (inngest_replace_rehearsal_report) ──────────────────────────────────────
printf '{"resource_changes":[{"address":"hcloud_server.inngest","change":{"actions":["delete","create"],"before":{"id":"123"}}}]}' > "$TMP/rh-plan.json"
printf '{"resource_changes":[{"address":"hcloud_server.inngest","change":{"actions":["create"],"before":null}}]}' > "$TMP/rh-plan-create.json"
mkdir -p "$TMP/rt"
printf 'scope=ok\nimage=would-refuse:image-version-mismatch\nnames=would-refuse:names-drift\nbundle=instrument-fault:x\n' > "$TMP/rt/inngest-preflight-verdicts.txt"
: > "$TMP/summary.md"
_rc=0
_cmd='gh workflow run apply-web-platform-infra.yml -f apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f expected_inngest_server_id=123 -f reason="<why>"'
_out="$(GITHUB_STEP_SUMMARY="$TMP/summary.md" RUNNER_TEMP="$TMP/rt" inngest_replace_rehearsal_report "$TMP/rh-plan.json" "$LIVE_ONE" 2>&1)" || _rc=$?
_s="$(cat "$TMP/summary.md")"
if [[ "$_rc" -eq 0 ]]; then pass; else fail "G4-19a: the report returns 0 (rc=${_rc})"; fi
if [[ "$_s" == *"Rehearsal — nothing applied"* ]]; then pass; else fail "G4-19b: the summary names the rehearsal: $_s"; fi
if [[ "$_s" == *'live soleur-inngest host id: `123`'* && "$_s" == *'before.id: `123`'* ]]; then pass; else fail "G4-19c: the summary carries the live id and the plan's before.id: $_s"; fi
if [[ "$_s" != *"gh workflow run"* && "$_out" != *"gh workflow run"* && "$_s" == *"2 interlock(s) would refuse and 1 could not run"* ]]; then pass; else fail "G4-19d: an interlock that would refuse or could not run WITHHOLDS the command: $_s / $_out"; fi
if [[ "$_s" == *"2 interlock(s) WOULD REFUSE a real dispatch"* ]]; then pass; else fail "G4-19e: two would-refuse lines must say 2 interlock(s) WOULD REFUSE: $_s"; fi
if [[ "$_s" == *'`image=would-refuse:image-version-mismatch`'* && "$_s" == *"1 interlock(s) reported an instrument-fault"* ]]; then pass; else fail "G4-19f: the verdict lines and the instrument-fault count are listed: $_s"; fi
if [[ "$_out" == *"::notice::[inngest-rehearsal] live_id=123 before_id=123 would_refuse=2 instrument_faults=1 command=withheld"* ]]; then pass; else fail "G4-19m: the log carries one ::notice:: verdict line even when the details go to the summary: $_out"; fi
printf 'scope=ok\nimage=ok\nnames=ok\n' > "$TMP/rt/inngest-preflight-verdicts.txt"
: > "$TMP/summary.md"
_out="$(GITHUB_STEP_SUMMARY="$TMP/summary.md" RUNNER_TEMP="$TMP/rt" inngest_replace_rehearsal_report "$TMP/rh-plan.json" "$LIVE_ONE" 2>&1)"
if [[ "$(cat "$TMP/summary.md")" != *"WOULD REFUSE"* && "$(cat "$TMP/summary.md")" == *'`scope=ok`'* ]]; then pass; else fail "G4-19g: all-ok verdicts must be listed and must not claim any interlock would refuse"; fi
if [[ "$(cat "$TMP/summary.md")" == *"$_cmd"* && "$_out" == *"real dispatch command: $_cmd"* && "$_out" == *"command=printed"* ]]; then pass; else fail "G4-19n: all-ok verdicts print the exact command to the summary AND the log: $_out"; fi
if [[ "$_out" == *"-f apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f expected_inngest_server_id="* ]]; then pass; else fail "G4-19j: confirm must sit immediately after apply_target (the B10 recipe sweep order): $_out"; fi
# Each withhold leg alone: one would-refuse with no fault, and one fault with no would-refuse.
printf 'scope=ok\nimage=would-refuse:image-version-mismatch\nnames=ok\n' > "$TMP/rt/inngest-preflight-verdicts.txt"
_o="$(env -u GITHUB_STEP_SUMMARY RUNNER_TEMP="$TMP/rt" bash -c "source '$GATE'; inngest_replace_rehearsal_report '$TMP/rh-plan.json' '$LIVE_ONE'" 2>&1)"
if [[ "$_o" != *"gh workflow run"* && "$_o" == *"would_refuse=1 instrument_faults=0 command=withheld"* ]]; then pass; else fail "G4-19t: one would-refuse alone withholds: $_o"; fi
printf 'scope=ok\nimage=ok\nnames=instrument-fault\n' > "$TMP/rt/inngest-preflight-verdicts.txt"
_o="$(env -u GITHUB_STEP_SUMMARY RUNNER_TEMP="$TMP/rt" bash -c "source '$GATE'; inngest_replace_rehearsal_report '$TMP/rh-plan.json' '$LIVE_ONE'" 2>&1)"
if [[ "$_o" != *"gh workflow run"* && "$_o" == *"would_refuse=0 instrument_faults=1 command=withheld"* ]]; then pass; else fail "G4-19u: one instrument-fault alone withholds: $_o"; fi
printf 'scope=ok\nimage=ok\nnames=ok\n' > "$TMP/rt/inngest-preflight-verdicts.txt"
# The command the report prints is judged by the same id-pin check the real dispatch runs: a plan whose before.id
# is not the live id, or a live row with a foreign name, withholds it even when every verdict is ok.
_o="$(env -u GITHUB_STEP_SUMMARY RUNNER_TEMP="$TMP/rt" bash -c "source '$GATE'; inngest_replace_rehearsal_report '$TMP/rh-plan.json' '$LIVE_124'" 2>&1)"
if [[ "$_o" != *"gh workflow run"* && "$_o" == *"command=withheld"* && "$_o" == *"id-pin check would refuse"* ]]; then pass; else fail "G4-19p: plan before.id 123 vs live 124 => the command is withheld: $_o"; fi
mk_live "$TMP/live-foreign.json" 123 not-inngest
_o="$(env -u GITHUB_STEP_SUMMARY RUNNER_TEMP="$TMP/rt" bash -c "source '$GATE'; inngest_replace_rehearsal_report '$TMP/rh-plan.json' '$TMP/live-foreign.json'" 2>&1)"
if [[ "$_o" != *"gh workflow run"* && "$_o" == *"command=withheld"* ]]; then pass; else fail "G4-19q: a live row whose name is not soleur-inngest => the command is withheld: $_o"; fi
printf 'scope=ok\nimage=ok\nnot a verdict line\n' > "$TMP/rt/inngest-preflight-verdicts.txt"
_o="$(env -u GITHUB_STEP_SUMMARY RUNNER_TEMP="$TMP/rt" bash -c "source '$GATE'; inngest_replace_rehearsal_report '$TMP/rh-plan.json' '$LIVE_ONE'" 2>&1)"
if [[ "$_o" != *"gh workflow run"* && "$_o" == *"missing or malformed"* ]]; then pass; else fail "G4-19r: a malformed verdict line => the command is withheld: $_o"; fi
rm -f "$TMP/rt/inngest-preflight-verdicts.txt"; : > "$TMP/summary.md"
_o="$(GITHUB_STEP_SUMMARY="$TMP/summary.md" RUNNER_TEMP="$TMP/rt" inngest_replace_rehearsal_report "$TMP/rh-plan.json" "$LIVE_ONE" 2>&1)"
if [[ "$_o" != *"gh workflow run"* && "$_o" == *"missing or malformed"* ]]; then pass; else fail "G4-19s: no verdicts file => the command is withheld: $_o"; fi
if [[ "$(cat "$TMP/summary.md")" == *"verdicts unavailable"* && "$(cat "$TMP/summary.md")" != *"WOULD REFUSE"* ]]; then pass; else fail "G4-19h: a missing verdicts file says the verdicts are unavailable"; fi
_o="$(env -u GITHUB_STEP_SUMMARY RUNNER_TEMP="$TMP/rt" bash -c "source '$GATE'; inngest_replace_rehearsal_report '$TMP/rh-plan-create.json' '$LIVE_NONE'" 2>&1)"
if [[ "$_o" != *"gh workflow run"* && "$_o" != *"expected_inngest_server_id="* && "$_o" == *"apply_target=inngest-host."* && "$_o" == *'before.id: `none`'* ]]; then pass; else fail "G4-19i: no live host => no replace command; the report names the birth path: $_o"; fi
_o="$(env -u GITHUB_STEP_SUMMARY RUNNER_TEMP="$TMP/rt" bash -c "source '$GATE'; inngest_replace_rehearsal_report '$TMP/rh-plan.json' '$LIVE_TWO'" 2>&1)"
if [[ "$_o" != *"gh workflow run"* && "$_o" == *"<multiple:2>"* ]]; then pass; else fail "G4-19k: two live servers => no dispatch command is printed: $_o"; fi
_o="$(env -u GITHUB_STEP_SUMMARY RUNNER_TEMP="$TMP/rt" bash -c "source '$GATE'; inngest_replace_rehearsal_report '$TMP/rh-plan.json' '$TMP/does-not-exist.json'" 2>&1)"
if [[ "$_o" != *"gh workflow run"* && "$_o" == *"<unreadable>"* ]]; then pass; else fail "G4-19l: an unreadable live read => no dispatch command is printed: $_o"; fi
# Under the caller's errexit (the plan step re-arms set -e), a jq that fails on a hostile document must not
# kill the report before it prints: it says <unreadable> and returns 0.
printf '{"servers":[1]}' > "$TMP/live-scalar.json"; printf 'not json' > "$TMP/rh-plan-junk.json"
_rc=0; _o="$(env -u GITHUB_STEP_SUMMARY RUNNER_TEMP="$TMP/rt" bash -eo pipefail -c "source '$GATE'; inngest_replace_rehearsal_report '$TMP/rh-plan-junk.json' '$TMP/live-scalar.json'; echo REPORT-RETURNED" 2>&1)" || _rc=$?
if [[ "$_rc" -eq 0 && "$_o" == *"REPORT-RETURNED"* && "$_o" == *"::notice::[inngest-rehearsal]"* ]]; then pass; else fail "G4-19o: under set -eo pipefail the report survives hostile documents and returns 0 (rc=${_rc}): $_o"; fi

# ── Harness row: the suite must RED when the pin is compared against itself ──────────────────────
# Mutations on a COPY of the lib (the real lib stays loaded), each neutering ONE comparison. The row that
# guards that comparison must stop holding under it, or the row proves nothing.
MUT4="$TMP/mut4"; mkdir -p "$MUT4"
cp "${DIR:?}/lib/inngest-host-replace-gate.sh" "${DIR:?}/lib/plan-gate-preamble.sh" "${MUT4:?}/"
_IDCMP='(\.servers\[0\]\.id | tostring) == \$pin and \$pin == \$b'
# M1: the live id is compared against the pin itself (the live read stops mattering).
sed "s/${_IDCMP}/\$pin == \$pin and \$pin == \$b/" "$MUT4/inngest-host-replace-gate.sh" > "$MUT4/m1.sh"
# M2: the pin is compared against itself instead of before.id.
sed "s/${_IDCMP}/(.servers[0].id | tostring) == \$pin and \$pin == \$pin/" "$MUT4/inngest-host-replace-gate.sh" > "$MUT4/m2.sh"
# M3: the pin is compared against itself on every side.
sed "s/${_IDCMP}/\$pin == \$pin and \$pin == \$pin/" "$MUT4/inngest-host-replace-gate.sh" > "$MUT4/m3.sh"
for _m in m1 m2 m3; do
  if cmp -s "$MUT4/$_m.sh" "$MUT4/inngest-host-replace-gate.sh"; then
    fail "G4-20-${_m}: HARNESS ABORT — the mutation matched NOTHING (the identity comparison drifted)"
  else
    pass
  fi
done
mut_holds() { # <mutant> <want_rc> <tag> <args...>: does the row still hold on the mutated copy?
  local m="$1"; shift
  # shellcheck source=/dev/null
  ( source "$MUT4/$m.sh"; id_row_holds "$1" "$2" inngest_replace_identity "${@:3}" )
}
# Controls: both rows hold on the unmutated lib; each must STOP holding under the mutation that targets it.
if id_row_holds 1 id-pin-mismatch inngest_replace_identity 123 "$LIVE_124" 123; then pass; else fail "G4-20a: control (live differs) must hold on the real lib"; fi
if id_row_holds 1 id-pin-mismatch inngest_replace_identity 123 "$LIVE_ONE" 124; then pass; else fail "G4-20b: control (before differs) must hold on the real lib"; fi
if mut_holds m1 1 id-pin-mismatch 123 "$LIVE_124" 123; then fail "G4-20c: with the live id compared against the pin itself, the live-differs row must RED but still holds (the row is vacuous)"; else pass; fi
if mut_holds m2 1 id-pin-mismatch 123 "$LIVE_ONE" 124; then fail "G4-20d: with the pin compared against itself (not before.id), the before-differs row must RED but still holds (the row is vacuous)"; else pass; fi
if mut_holds m3 1 id-pin-mismatch 123 "$LIVE_124" 123 || mut_holds m3 1 id-pin-mismatch 123 "$LIVE_ONE" 124 || mut_holds m3 1 id-pin-mismatch 124 "$LIVE_ONE" 123; then
  fail "G4-20e: with the pin compared against itself on every side, a one-value-differs row must RED but one still holds"
else pass; fi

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
# A FLOOR set to the CURRENT count (raised in the same edit that adds an assertion): a floor, not
# equality, so a legitimately-added assertion does not redden the suite, but with no slack so a
# deleted assertion does.
_ran=$((passes + fails))
if [[ "$_ran" -lt 169 ]]; then
  fails=$((fails + 1))
  printf '  FAIL ANTI-VACUITY: only %s assertions ran, floor is 169. Arms were deleted, skipped, or the suite exited early.\n' "$_ran"
else
  printf '  ok   anti-vacuity floor: %s assertions ran (floor 169)\n' "$_ran"
fi

echo ""
echo "=== test-inngest-host-replace-gate.sh: ${passes} passed, ${fails} failed ==="
[ "$fails" -eq 0 ] || exit 1
