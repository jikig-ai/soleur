#!/usr/bin/env bash
# Tests for tests/scripts/lib/workspaces-luks-recut-gate.sh (sourced by the workspaces_luks_recut
# job in .github/workflows/apply-web-platform-infra.yml, #6855 / #6812).
#
# The gate reads a `terraform show -json <plan>` document and PASSes (rc=0) iff the plan is EXACTLY
# the scoped workspaces-luks RECUT: hcloud_volume.workspaces_luks REPLACED (actions include BOTH
# "delete" AND "create") OR the RECOVERY bare create (["create"] with before==null), plus
# hcloud_volume_attachment.workspaces_luks re-CREATED, with web-1's then-serving plaintext /mnt/data
# volume + its attachment + the web-1 server PRESERVED (untouched), the passphrase + its doppler_secret REUSED
# (untouched — NOT re-minted), the replaced-volume id matching the operator-supplied expected id
# (when provided), and nothing else out of scope.
#
# HISTORICAL since #6604 step 7: the recut is retired (the LUKS volume carries prevent_destroy, so
# the job's -replace plan-fails first) and web-1's plaintext volume is out of state. The fixtures
# model the 2026-07 recut plan shape; they pin the gate's decision logic, not today's topology.
#
# Non-vacuity discipline (RED-verification for a gating primitive): each FAIL fixture differs from
# the PASS fixture by ONE mutation of the exact class the gate must catch. Deterministic; no network.
# All fixtures are SYNTHESIZED (cq-test-fixtures-synthesized-only) — modeled on the -replace plan
# shape; no captured real plan.
#
# Run: bash tests/scripts/test-workspaces-luks-recut-gate.sh

set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/scripts/lib/workspaces-luks-recut-gate.sh
source "${DIR}/lib/workspaces-luks-recut-gate.sh"

passes=0
fails=0
pass() { passes=$((passes + 1)); }
fail() { fails=$((fails + 1)); echo "FAIL: $1" >&2; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

ORPHAN_ID="106406962"   # the orphaned LUKS volume the operator authorizes destroying
LIVE_ID="105149570"     # web-1's then-serving plaintext volume (retired #6604 step 7) — never the destroy target

# A resource_change object with the given address + actions array (no `before`).
rc_obj() { printf '{"address":"%s","change":{"actions":[%s]}}' "$1" "$2"; }
# A resource_change object carrying a `before.id` (the physical volume being acted on).
rc_obj_id() { printf '{"address":"%s","change":{"actions":[%s],"before":{"id":"%s"}}}' "$1" "$2" "$3"; }
write_plan() { printf '{"resource_changes":[%s]}' "$1" > "$TMP/plan.json"; }

# The scoped recut: the LUKS volume shows a REPLACE (["delete","create"]) carrying the orphaned id;
# its attachment shows a REPLACE too.
VOL_REPLACE_ID="$(rc_obj_id 'hcloud_volume.workspaces_luks' '"delete","create"' "$ORPHAN_ID")"
ATT_REPLACE="$(rc_obj 'hcloud_volume_attachment.workspaces_luks' '"delete","create"')"
# The (retired) web-1 plaintext volume/attachment + web-1 server appear as no-op (untargeted deps).
OLDVOL_NOOP="$(rc_obj 'hcloud_volume.workspaces[\"web-1\"]' '"no-op"')"
OLDATT_NOOP="$(rc_obj 'hcloud_volume_attachment.workspaces[\"web-1\"]' '"no-op"')"
WEB1_NOOP="$(rc_obj 'hcloud_server.web[\"web-1\"]' '"no-op"')"
# The passphrase + its doppler_secret are untouched (no-op) — the recut reuses the existing key.
PW_NOOP="$(rc_obj 'random_password.workspaces_luks' '"no-op"')"
SECRET_NOOP="$(rc_obj 'doppler_secret.workspaces_luks_key' '"no-op"')"

# The canonical PASS fixture.
PASS_SET="${VOL_REPLACE_ID},${ATT_REPLACE},${OLDVOL_NOOP},${OLDATT_NOOP},${WEB1_NOOP},${PW_NOOP},${SECRET_NOOP}"

# --- Test 1: PASS — exact scoped recut, id-pinned to the orphaned volume ---
write_plan "${PASS_SET}"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then pass; else fail "Test 1: exact scoped recut (id-pinned) should PASS"; fi

# --- Test 2 (recovery arm): bare volume create with before==null + expected id ⇒ PASS ---
# A stranded destroy-before-create partial apply leaves the volume absent; a re-dispatch plans a
# bare create. The gate ACCEPTS it (fresh empty volume, no live data touched); the id-pin is a no-op
# because there is no before.id to destroy.
write_plan "$(rc_obj 'hcloud_volume.workspaces_luks' '"create"'),$(rc_obj 'hcloud_volume_attachment.workspaces_luks' '"create"'),${PW_NOOP},${SECRET_NOOP}"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then pass; else fail "Test 2: recovery bare create (before null) should PASS"; fi

# --- Test 3: volume shows only ["delete"]/["forget"] (no recreate) ⇒ ABORT ---
write_plan "$(rc_obj_id 'hcloud_volume.workspaces_luks' '"delete"' "$ORPHAN_ID"),${ATT_REPLACE},${PW_NOOP},${SECRET_NOOP}"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then fail "Test 3a: bare volume delete should ABORT"; else pass; fi
write_plan "$(rc_obj_id 'hcloud_volume.workspaces_luks' '"forget"' "$ORPHAN_ID"),${ATT_REPLACE},${PW_NOOP},${SECRET_NOOP}"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then fail "Test 3b: bare volume forget should ABORT"; else pass; fi

# --- Test 4: web-1 plaintext volume hcloud_volume.workspaces["web-1"] touched ⇒ ABORT ---
write_plan "${VOL_REPLACE_ID},${ATT_REPLACE},$(rc_obj 'hcloud_volume.workspaces[\"web-1\"]' '"delete","create"'),${PW_NOOP},${SECRET_NOOP}"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then fail "Test 4: touching the web-1 plaintext volume should ABORT"; else pass; fi

# --- Test 5: web-1 plaintext attachment touched ⇒ ABORT ---
write_plan "${VOL_REPLACE_ID},${ATT_REPLACE},$(rc_obj 'hcloud_volume_attachment.workspaces[\"web-1\"]' '"delete"'),${PW_NOOP},${SECRET_NOOP}"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then fail "Test 5: touching the web-1 plaintext attachment should ABORT"; else pass; fi

# --- Test 6: web-1 server touched ⇒ ABORT (cx33 unrebuildable) ---
write_plan "${VOL_REPLACE_ID},${ATT_REPLACE},$(rc_obj 'hcloud_server.web[\"web-1\"]' '"delete","create"'),${PW_NOOP},${SECRET_NOOP}"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then fail "Test 6: replacing the web-1 server should ABORT"; else pass; fi

# --- Test 7: passphrase re-minted (create/update) ⇒ ABORT (F4 header loss; create INCLUDED) ---
write_plan "${VOL_REPLACE_ID},${ATT_REPLACE},$(rc_obj 'random_password.workspaces_luks' '"create"'),${SECRET_NOOP}"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then fail "Test 7a: passphrase create/re-mint should ABORT"; else pass; fi
write_plan "${VOL_REPLACE_ID},${ATT_REPLACE},$(rc_obj 'random_password.workspaces_luks' '"update"'),${SECRET_NOOP}"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then fail "Test 7b: passphrase update should ABORT"; else pass; fi

# --- Test 8: doppler_secret.workspaces_luks_key touched ⇒ ABORT ---
write_plan "${VOL_REPLACE_ID},${ATT_REPLACE},${PW_NOOP},$(rc_obj 'doppler_secret.workspaces_luks_key' '"update"')"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then fail "Test 8: touching the doppler_secret should ABORT"; else pass; fi

# --- Test 8w (#9377): the web-class key copy doppler_secret.workspaces_luks_web_key touched ⇒ ABORT ---
# It holds the web host class's OWN passphrase (a distinct generator since #9377, not a copy of web-1's); a create or
# update strands that class's at-rest data the same way a touch on the original pair would.
# The address is in named_live (excluded from out_of_scope), so luks_passphrase_touched is its SOLE catcher.
write_plan "${VOL_REPLACE_ID},${ATT_REPLACE},${PW_NOOP},${SECRET_NOOP},$(rc_obj 'doppler_secret.workspaces_luks_web_key' '"create"')"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then fail "Test 8w-a: web key copy create should ABORT"; else pass; fi
write_plan "${VOL_REPLACE_ID},${ATT_REPLACE},${PW_NOOP},${SECRET_NOOP},$(rc_obj 'doppler_secret.workspaces_luks_web_key' '"update"')"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then fail "Test 8w-b: web key copy update should ABORT"; else pass; fi
write_plan "${VOL_REPLACE_ID},${ATT_REPLACE},${PW_NOOP},${SECRET_NOOP},$(rc_obj 'doppler_secret.workspaces_luks_web_key' '"no-op"')"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then pass; else fail "Test 8w-c: web key copy no-op should still PASS"; fi

# --- Test 8x (#9377 decision A1): the NEW web-class passphrase random_password.workspaces_luks_web touched ⇒ ABORT ---
# Same reasoning as 8w: it is in named_live (excluded from out_of_scope), so luks_passphrase_touched is its SOLE catcher.
write_plan "${VOL_REPLACE_ID},${ATT_REPLACE},${PW_NOOP},${SECRET_NOOP},$(rc_obj 'random_password.workspaces_luks_web' '"create"')"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then fail "Test 8x-a: web-class passphrase create should ABORT"; else pass; fi
write_plan "${VOL_REPLACE_ID},${ATT_REPLACE},${PW_NOOP},${SECRET_NOOP},$(rc_obj 'random_password.workspaces_luks_web' '"update"')"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then fail "Test 8x-b: web-class passphrase update should ABORT"; else pass; fi
write_plan "${VOL_REPLACE_ID},${ATT_REPLACE},${PW_NOOP},${SECRET_NOOP},$(rc_obj 'random_password.workspaces_luks_web' '"no-op"')"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then pass; else fail "Test 8x-c: web-class passphrase no-op should still PASS"; fi

# --- Test 9: doppler_service_token.workspaces_luks touched ⇒ ABORT (out_of_scope) ---
write_plan "${VOL_REPLACE_ID},${ATT_REPLACE},${PW_NOOP},${SECRET_NOOP},$(rc_obj 'doppler_service_token.workspaces_luks' '"update"')"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then fail "Test 9: touching the service token should ABORT (out_of_scope)"; else pass; fi

# --- Test 10: any un-enumerated address with a positive action ⇒ ABORT ---
write_plan "${VOL_REPLACE_ID},${ATT_REPLACE},${PW_NOOP},${SECRET_NOOP},$(rc_obj 'hcloud_server.inngest' '"delete","create"')"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then fail "Test 10: an out-of-scope resource action should ABORT"; else pass; fi

# --- Test 11: a delete/forget of an out-of-scope resource ⇒ ABORT (resource_deletes) ---
write_plan "${VOL_REPLACE_ID},${ATT_REPLACE},${PW_NOOP},${SECRET_NOOP},$(rc_obj 'hcloud_volume.registry' '"delete"')"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then fail "Test 11: an out-of-scope delete should ABORT (resource_deletes)"; else pass; fi

# --- Test 12: attachment missing its create ⇒ ABORT (new volume unmounted) ---
write_plan "${VOL_REPLACE_ID},$(rc_obj 'hcloud_volume_attachment.workspaces_luks' '"delete"'),${PW_NOOP},${SECRET_NOOP}"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then fail "Test 12: attachment without a create should ABORT"; else pass; fi

# --- Test 13: malformed / missing plan JSON ⇒ fail-closed (rc=1) ---
if workspaces_luks_recut_gate "$TMP/does-not-exist.json" "$ORPHAN_ID" >/dev/null; then fail "Test 13a: missing plan JSON should fail-closed"; else pass; fi
printf 'not json{{{' > "$TMP/bad.json"
if workspaces_luks_recut_gate "$TMP/bad.json" "$ORPHAN_ID" >/dev/null; then fail "Test 13b: malformed plan JSON should fail-closed"; else pass; fi

# --- Test 14: PASS survives create_before_destroy ordering (["create","delete"]) ---
write_plan "$(rc_obj_id 'hcloud_volume.workspaces_luks' '"create","delete"' "$ORPHAN_ID"),${ATT_REPLACE},${OLDVOL_NOOP},${OLDATT_NOOP},${WEB1_NOOP},${PW_NOOP},${SECRET_NOOP}"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then pass; else fail "Test 14: create_before_destroy replace ordering should PASS"; fi

# --- Test 15 (ID-PIN): replace whose before.id is the LIVE volume id ⇒ ABORT ---
# The address-drift catastrophe: state maps hcloud_volume.workspaces_luks → the live volume's
# physical id. The id-pin catches it even though every address-based counter reads 0.
write_plan "$(rc_obj_id 'hcloud_volume.workspaces_luks' '"delete","create"' "$LIVE_ID"),${ATT_REPLACE},${OLDVOL_NOOP},${OLDATT_NOOP},${WEB1_NOOP},${PW_NOOP},${SECRET_NOOP}"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then fail "Test 15: replace of the WRONG physical id (live volume) should ABORT (id-pin)"; else pass; fi

# --- Test 16 (ID-PIN skipped): same wrong-id replace but NO expected id ⇒ PASS (backward compat) ---
# When the caller passes no expected id, the id-pin is skipped and only the address model applies.
write_plan "$(rc_obj_id 'hcloud_volume.workspaces_luks' '"delete","create"' "$LIVE_ID"),${ATT_REPLACE},${OLDVOL_NOOP},${OLDATT_NOOP},${WEB1_NOOP},${PW_NOOP},${SECRET_NOOP}"
if workspaces_luks_recut_gate "$TMP/plan.json" >/dev/null; then pass; else fail "Test 16: replace with no expected id should PASS (id-pin skipped, address model only)"; fi

# --- Test 17: volume update-in-place (no replace, no recovery create) ⇒ ABORT ---
write_plan "$(rc_obj_id 'hcloud_volume.workspaces_luks' '"update"' "$ORPHAN_ID"),${ATT_REPLACE},${PW_NOOP},${SECRET_NOOP}"
if workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID" >/dev/null; then fail "Test 17: volume update-in-place should ABORT"; else pass; fi

# --- Test 18 (recovery arm, no expected id): bare create with before null ⇒ PASS ---
write_plan "$(rc_obj 'hcloud_volume.workspaces_luks' '"create"'),$(rc_obj 'hcloud_volume_attachment.workspaces_luks' '"create"'),${PW_NOOP},${SECRET_NOOP}"
if workspaces_luks_recut_gate "$TMP/plan.json" >/dev/null; then pass; else fail "Test 18: recovery bare create (no expected id) should PASS"; fi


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
GATE="${_PG_DIR}/lib/workspaces-luks-recut-gate.sh"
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
  workspaces_luks_recut_gate 1 "unclassifiable plan entry" "$TMP/pg-d5.json"
gate_check "A1 (D5): the ABORT is the preamble's and names this gate" \
  workspaces_luks_recut_gate 1 "workspaces_luks_recut_gate: ABORT — unclassifiable" "$TMP/pg-d5.json"
gate_check "A2 (D6): a SCALAR .change => fail-closed ABORT" \
  workspaces_luks_recut_gate 1 "unclassifiable plan entry" "$TMP/pg-d6.json"
gate_check "A2 (D6): the ABORT names the offending address" \
  workspaces_luks_recut_gate 1 "hcloud_volume.workspaces" "$TMP/pg-d6.json"

# 4.1b (#9377): the passphrase arm names the web-class key copy. SOLE guard (the address is excluded
# from out_of_scope via named_live), proven by deleting just that clause of the arm.
write_plan "${VOL_REPLACE_ID},${ATT_REPLACE},${PW_NOOP},${SECRET_NOOP},$(rc_obj 'doppler_secret.workspaces_luks_web_key' '"update"')"
gate_mutate_and_check "4.1b: luks_passphrase_touched names doppler_secret.workspaces_luks_web_key" \
  's/ or \.address == "doppler_secret\.workspaces_luks_web_key"//' \
  workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID"

# 4.1c (#9377): the passphrase arm names the NEW web-class password, proven the same way as 4.1b.
write_plan "${VOL_REPLACE_ID},${ATT_REPLACE},${PW_NOOP},${SECRET_NOOP},$(rc_obj 'random_password.workspaces_luks_web' '"update"')"
gate_mutate_and_check "4.1c: luks_passphrase_touched names random_password.workspaces_luks_web" \
  's/ or \.address == "random_password\.workspaces_luks_web")/)/' \
  workspaces_luks_recut_gate "$TMP/plan.json" "$ORPHAN_ID"

# 4.2 (#9377 review; #8385 slice 3 moved job body to workspaces-luks-recut.yml): the operator-facing ABORT message in the WORKFLOW names every address the gate counts. It listed
# only web-1's pair after the gate learned the web-class pair, so the checklist an operator reads pointed at the wrong
# resources. Boundary-matched (`random_password.workspaces_luks` is not satisfied by its `_web` sibling).
_RC_WF="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/.github/workflows/workspaces-luks-recut.yml"
_rc_msg="$(grep -F 'workspaces-luks-recut destroy-guard ABORTED' "$_RC_WF" || true)"
_rc_missing=''
if [[ -z "$_rc_msg" ]]; then _rc_missing=' (message line not found)'; fi
for _rc_a in random_password.workspaces_luks doppler_secret.workspaces_luks_key random_password.workspaces_luks_web doppler_secret.workspaces_luks_web_key; do
  grep -qE "(^|[^A-Za-z0-9_])${_rc_a//./\\.}([^A-Za-z0-9_]|\$)" <<<"$_rc_msg" || _rc_missing="${_rc_missing} ${_rc_a}"
done
if [[ -z "$_rc_missing" ]]; then pass; else fail "Test 4.2: the workflow's recut ABORT message must name all four counted passphrase addresses; missing:${_rc_missing}"; fi

gate_mutate_layered "A4: classifiability call (invoked, not merely sourced)" \
  's/^  plan_gate_assert_classifiable .*/  :/' \
  "unclassifiable plan entry" "plan is NOT the exact scoped" \
  workspaces_luks_recut_gate "$TMP/pg-d5.json"

# ── #6604 PR B + #8385 slice 3 (Guard 3): workspaces_luks_recut split wiring & hard-retirement ──
# prevent_destroy refuses the -replace only while hcloud_volume.workspaces_luks is in state. With the
# volume out of state and the attachment still in it, this job plans a bare create (the gate's
# recovery arm PASSes it) plus an attachment replace that detaches the sole copy. So the job's FIRST
# step refuses every dispatch. Parsed as YAML (a grep would match the job-header prose), and the
# step body is EXECUTED under GitHub's own shell flags rather than read.
APPLY_WF="${_PG_DIR}/../../.github/workflows/apply-web-platform-infra.yml"
RECUT_WF="${_PG_DIR}/../../.github/workflows/workspaces-luks-recut.yml"
WF_DIR="${_PG_DIR}/../../.github/workflows"
if ! python3 -c 'import yaml' 2>/dev/null; then
  printf '[FATAL] Guard 3 requires PyYAML in python3 (network pip install forbidden)\n' >&2
  exit 1
fi
RETIRE_META="$(python3 - "$RECUT_WF" "$TMP/recut-step0.sh" <<'PY'
import sys, yaml
job = ((yaml.safe_load(open(sys.argv[1])) or {}).get("jobs") or {}).get("workspaces_luks_recut") or {}
st = (job.get("steps") or [{}])[0]
open(sys.argv[2], "w").write(str(st.get("run") or ""))
print(f"run={int(bool(st.get('run')))} uses={int('uses' in st)} if={int('if' in st)} coe={int(bool(st.get('continue-on-error')))} shell={st.get('shell', 'default')}")
PY
)" || { fail "R1: python3 parser exited non-zero"; RETIRE_META=""; }
if [[ "$RETIRE_META" == "run=1 uses=0 if=0 coe=0 shell=default" ]]; then pass
else fail "R1: workspaces_luks_recut's FIRST step must be an unconditional, non-soft run: step (got: ${RETIRE_META:-<no job>})"; fi
_rrc=0
_rout="$(env -i PATH="$PATH" bash --noprofile --norc -eo pipefail "$TMP/recut-step0.sh" 2>&1)" || _rrc=$?
if [[ "$_rrc" == 1 && "$_rout" == *"::error::"*"#6604"* && "$_rout" == *"new PR"* ]]; then pass
else fail "R2: workspaces_luks_recut's first step must print ::error:: naming #6604 and the new-PR recovery, then exit 1 (rc=${_rrc} out=${_rout:0:160})"; fi

# Guard 3 (#8385 slice 3, #13782): structural caller/callee wiring + mutation matrix.
# CONTRACT & RESIDUALS:
#   Guards: apply-web-platform-infra.yml is the SOLE caller across .github/workflows/*.{yml,yaml} of
#           ./.github/workflows/workspaces-luks-recut.yml with concurrency: web-1-swap, workflow-level
#           concurrency, exact with:/secrets: mappings (never secrets: inherit), callee workflow_call-only,
#           single job, no defaults.run.shell, no post-step-0 if: always()/failure()/!cancelled() (case-
#           insensitive) except a strictly bounded no-secrets summary step, environment: workspaces-luks-cutover,
#           runs-on/timeout-minutes/permissions, redeclared env:, omitted concurrency:, and step 0 exit 1.
#   R1 (residual): GitHub Actions org/repo-level reusable workflow calls from EXTERNAL repositories are
#                  out of scope (this repo is private and Guard 3 sweeps local .github/workflows/*.{yml,yaml}).
_G3_RC=0
_G3_OUT="$(python3 - "$APPLY_WF" "$RECUT_WF" "$WF_DIR" <<'PY'
import copy, glob, os, re, sys, yaml

YAML_LOADER = getattr(yaml, "CSafeLoader", yaml.SafeLoader)

apply_raw = open(sys.argv[1]).read()
recut_raw = open(sys.argv[2]).read()
wf_dir = sys.argv[3]

def load_doc(text):
    d = yaml.load(text, Loader=YAML_LOADER) or {}
    if True in d and "on" not in d:
        d["on"] = d.pop(True)
    return d

def check_wiring(caller_doc, callee_doc, other_callers=None):
    errs = []
    if other_callers:
        errs.append(f"unexpected extra callers of workspaces-luks-recut.yml: {other_callers}")
    wf_conc = caller_doc.get("concurrency") or {}
    if not (isinstance(wf_conc, dict) and wf_conc.get("group") == "terraform-apply-web-platform-host"):
        errs.append(f"caller workflow concurrency mismatch: {wf_conc!r}")
    c_jobs = caller_doc.get("jobs") or {}
    if not c_jobs:
        errs.append("caller jobs map empty")
        return errs
    # Ensure no second job in apply-web-platform-infra.yml also calls workspaces-luks-recut.yml
    recut_callers = [jn for jn, jv in c_jobs.items() if isinstance(jv, dict) and "workspaces-luks-recut.yml" in str(jv.get("uses") or "")]
    if recut_callers != ["workspaces_luks_recut"]:
        errs.append(f"caller jobs invoking recut must be ['workspaces_luks_recut'], got {recut_callers!r}")
    cj = c_jobs.get("workspaces_luks_recut")
    if not isinstance(cj, dict):
        errs.append("caller missing workspaces_luks_recut job")
        return errs
    if cj.get("uses") != "./.github/workflows/workspaces-luks-recut.yml":
        errs.append(f"caller uses mismatch: {cj.get('uses')!r}")
    if cj.get("if") != "github.event_name == 'workflow_dispatch' && inputs.apply_target == 'workspaces-luks-recut'":
        errs.append(f"caller if mismatch: {cj.get('if')!r}")
    cc = cj.get("concurrency") or {}
    if not (isinstance(cc, dict) and cc.get("group") == "web-1-swap" and cc.get("cancel-in-progress") is False):
        errs.append(f"caller concurrency must pin web-1-swap/false, got {cc!r}")
    if "permissions" in cj and cj["permissions"] != {"contents": "read"}:
        errs.append(f"caller job permissions widened: {cj['permissions']!r}")
    c_with = cj.get("with") or {}
    expected_with = {"confirm", "expected_luks_volume_id", "reason"}
    if not isinstance(c_with, dict) or set(c_with.keys()) != expected_with:
        errs.append(f"caller with: keys mismatch: {sorted(c_with.keys()) if isinstance(c_with, dict) else c_with!r}")
    csec = cj.get("secrets")
    expected_secs = {"DOPPLER_TOKEN_INFRA_PRIVILEGED", "DOPPLER_TOKEN"}
    if csec == "inherit" or not isinstance(csec, dict) or set(csec.keys()) != expected_secs:
        errs.append(f"caller secrets must be exact mapping {sorted(expected_secs)}, not {csec!r}")
    else:
        for k in expected_secs:
            if csec.get(k) != f"${{{{ secrets.{k} }}}}":
                errs.append(f"caller secret {k} mismatch: {csec.get(k)!r}")
    if "environment" in cj or "steps" in cj:
        errs.append("caller job must not declare environment or steps")

    on_block = callee_doc.get("on")
    if not isinstance(on_block, dict) or set(on_block.keys()) != {"workflow_call"}:
        errs.append(f"callee on: must be workflow_call only, got {on_block!r}")
    else:
        wc = on_block.get("workflow_call") or {}
        wc_secs = wc.get("secrets") or {}
        if not isinstance(wc_secs, dict) or set(wc_secs.keys()) != expected_secs:
            errs.append(f"callee workflow_call.secrets mismatch: {wc_secs!r}")
        else:
            if (wc_secs.get("DOPPLER_TOKEN_INFRA_PRIVILEGED") or {}).get("required") is not True:
                errs.append("callee DOPPLER_TOKEN_INFRA_PRIVILEGED must be required: true")
            if (wc_secs.get("DOPPLER_TOKEN") or {}).get("required") is not False:
                errs.append("callee DOPPLER_TOKEN must be required: false")
    if (callee_doc.get("permissions") or {}) != {"contents": "read"}:
        errs.append(f"callee permissions mismatch: {callee_doc.get('permissions')!r}")
    if ((callee_doc.get("defaults") or {}).get("run") or {}).get("shell"):
        errs.append("callee workflow must not override defaults.run.shell")
    c_env = caller_doc.get("env") or {}
    k_env = callee_doc.get("env") or {}
    for ek in ("TERRAFORM_VERSION", "TF_VAR_terraform_version", "INFRA_DIR"):
        if not k_env.get(ek) or k_env.get(ek) != c_env.get(ek):
            errs.append(f"callee env.{ek} mismatch ({k_env.get(ek)!r} vs {c_env.get(ek)!r})")
    if "concurrency" in callee_doc:
        errs.append("callee workflow must omit concurrency:")
    k_jobs = callee_doc.get("jobs") or {}
    if set(k_jobs.keys()) != {"workspaces_luks_recut"}:
        errs.append(f"callee must declare exactly 1 job (workspaces_luks_recut), got {sorted(k_jobs.keys())!r}")
        return errs
    kj = k_jobs["workspaces_luks_recut"]
    if not isinstance(kj, dict):
        errs.append("callee missing workspaces_luks_recut job")
        return errs
    if kj.get("environment") != "workspaces-luks-cutover":
        errs.append(f"callee environment mismatch: {kj.get('environment')!r}")
    if kj.get("runs-on") != "ubuntu-24.04":
        errs.append(f"callee runs-on mismatch: {kj.get('runs-on')!r}")
    tm = kj.get("timeout-minutes")
    if not isinstance(tm, int) or tm <= 0 or tm > 60:
        errs.append(f"callee timeout-minutes out of bounds (1..60): {tm!r}")
    if "permissions" in kj and kj["permissions"] != {"contents": "read"}:
        errs.append(f"callee job permissions widened: {kj['permissions']!r}")
    if ((kj.get("defaults") or {}).get("run") or {}).get("shell"):
        errs.append("callee job must not override defaults.run.shell")
    if "concurrency" in kj:
        errs.append("callee job must omit concurrency:")
    steps = kj.get("steps") or []
    st0 = steps[0] if steps else {}
    run0 = str(st0.get("run") or "")
    if not run0 or "exit 1" not in run0 or "#6604" not in run0 or "if" in st0 or st0.get("continue-on-error"):
        errs.append("callee step 0 missing unconditional retired #6604 exit 1")
    for idx, st in enumerate(steps[1:], start=1):
        st_if = str((st or {}).get("if") or "")
        if re.search(r'(?:\b(?:always|failure)\s*\(|!\s*cancelled\s*\()', st_if, re.I):
            st_run = str((st or {}).get("run") or "")
            st_env = (st or {}).get("env") or {}
            env_has_secrets = "secrets." in str(st_env)
            # Summary step may only write static/status markdown to GITHUB_STEP_SUMMARY (no secrets, no execs)
            has_disallowed_cmd = bool(re.search(
                r'\b(terraform|doppler|ssh|curl|wget|hcloud|python|python3|node|bun|bash|sh|gh|git|eval|exec|base64|nc|socat)\b|\$\(|`',
                st_run,
            ))
            is_summary_only = (
                idx == len(steps) - 1
                and "uses" not in (st or {})
                and not env_has_secrets
                and "GITHUB_STEP_SUMMARY" in st_run
                and "secrets." not in st_run
                and not has_disallowed_cmd
            )
            if not is_summary_only:
                errs.append(f"callee step {idx} carries forbidden if: {st_if!r} bypassing step 0 retirement")
    return errs

def scan_extra_callers(directory):
    found = []
    paths = sorted(glob.glob(os.path.join(directory, "*.yml")) + glob.glob(os.path.join(directory, "*.yaml")))
    for wf_path in paths:
        bn = os.path.basename(wf_path)
        if bn in ("apply-web-platform-infra.yml", "workspaces-luks-recut.yml"):
            continue
        raw = open(wf_path).read()
        if "workspaces-luks-recut" not in raw:
            continue
        doc = load_doc(raw)
        for jn, jv in (doc.get("jobs") or {}).items():
            if isinstance(jv, dict) and "workspaces-luks-recut.yml" in str(jv.get("uses") or ""):
                found.append(f"{bn}:{jn}")
    return found

caller = load_doc(apply_raw)
callee = load_doc(recut_raw)

# Scan every other workflow in .github/workflows/*.{yml,yaml} for stray callers of workspaces-luks-recut.yml
extra_callers = scan_extra_callers(wf_dir)

results = []
def record(tag, ok, detail=""):
    results.append((tag, ok, detail))

def expect_red(tag, errs, needle):
    joined = "; ".join(errs)
    record(tag, len(errs) > 0 and needle in joined, f"expected '{needle}', got '{joined}'")

e_real = check_wiring(caller, callee, extra_callers)
record("W1_REAL", len(e_real) == 0, "; ".join(e_real))

# M1: remove retired step 0 so terraform plan becomes reachable -> MUST fail
c_m1 = copy.deepcopy(callee)
c_m1["jobs"]["workspaces_luks_recut"]["steps"].pop(0)
expect_red("M1_STEP0", check_wiring(caller, c_m1), "step 0 missing")

# M2a: add workflow_dispatch trigger to callee -> MUST fail
c_m2a = copy.deepcopy(callee)
c_m2a["on"]["workflow_dispatch"] = {}
expect_red("M2A_TRIGGER", check_wiring(caller, c_m2a), "workflow_call only")

# M2b: drop environment: workspaces-luks-cutover -> MUST fail
c_m2b = copy.deepcopy(callee)
del c_m2b["jobs"]["workspaces_luks_recut"]["environment"]
expect_red("M2B_ENV", check_wiring(caller, c_m2b), "environment mismatch")

# M2c: replace named secrets with secrets: inherit -> MUST fail
p_m2c = copy.deepcopy(caller)
p_m2c["jobs"]["workspaces_luks_recut"]["secrets"] = "inherit"
expect_red("M2C_INHERIT", check_wiring(p_m2c, callee), "caller secrets must be exact mapping")

# M2d: drop caller concurrency: web-1-swap -> MUST fail
p_m2d = copy.deepcopy(caller)
del p_m2d["jobs"]["workspaces_luks_recut"]["concurrency"]
expect_red("M2D_CONC", check_wiring(p_m2d, callee), "web-1-swap")

# M3: drop caller uses: or empty caller jobs -> MUST fail
p_m3a = copy.deepcopy(caller)
del p_m3a["jobs"]["workspaces_luks_recut"]["uses"]
p_m3b = copy.deepcopy(caller)
p_m3b["jobs"] = {}
record("M3_DISPATCH", len(check_wiring(p_m3a, callee)) > 0 and len(check_wiring(p_m3b, callee)) > 0, "dispatch vacuity not caught")

# M5a: post-step-0 if: always() / ALWAYS() / !cancelled() bypasses (G3-01 / PAT-03 / SE-02) -> MUST fail
c_m5a = copy.deepcopy(callee)
c_m5a["jobs"]["workspaces_luks_recut"]["steps"][1]["if"] = "always()"
expect_red("M5A_IF_ALWAYS", check_wiring(caller, c_m5a), "forbidden if:")
c_m5a2 = copy.deepcopy(callee)
c_m5a2["jobs"]["workspaces_luks_recut"]["steps"][1]["if"] = "ALWAYS()"
expect_red("M5A2_IF_UPPER", check_wiring(caller, c_m5a2), "forbidden if:")
c_m5a3 = copy.deepcopy(callee)
c_m5a3["jobs"]["workspaces_luks_recut"]["steps"][1]["if"] = "!cancelled()"
expect_red("M5A3_IF_NOT_CANCELLED", check_wiring(caller, c_m5a3), "forbidden if:")

# M5f: summary step carrying secrets.* in env: -> MUST fail (TD-E2)
c_m5f = copy.deepcopy(callee)
c_m5f["jobs"]["workspaces_luks_recut"]["steps"][-1]["env"] = {"TOK": "${{ secrets.DOPPLER_TOKEN }}"}
expect_red("M5F_SUMMARY_SECRETS", check_wiring(caller, c_m5f), "forbidden if:")

# M5g: stray .yaml caller in workflow directory -> MUST fail (PAT-03 / TD-E2 / SE-02)
import tempfile
with tempfile.TemporaryDirectory() as td:
    open(os.path.join(td, "stray-caller.yaml"), "w").write(
        "on: workflow_dispatch\njobs:\n  sneak:\n    uses: ./.github/workflows/workspaces-luks-recut.yml\n"
    )
    stray = scan_extra_callers(td)
    expect_red("M5G_STRAY_YAML", check_wiring(caller, callee, stray), "stray-caller.yaml:sneak")

# M5b: defaults.run.shell override (G3-02) -> MUST fail
c_m5b = copy.deepcopy(callee)
c_m5b["defaults"] = {"run": {"shell": "sh"}}
expect_red("M5B_SHELL", check_wiring(caller, c_m5b), "defaults.run.shell")

# M5c: 2nd callee job bypassing step 0 (G3-04) -> MUST fail
c_m5c = copy.deepcopy(callee)
c_m5c["jobs"]["bypass"] = {"runs-on": "ubuntu-24.04", "steps": [{"run": "echo bypass"}]}
expect_red("M5C_SECOND_JOB", check_wiring(caller, c_m5c), "exactly 1 job")

# M5d: extra caller secret + widened job permissions (G3-06) -> MUST fail
p_m5d = copy.deepcopy(caller)
p_m5d["jobs"]["workspaces_luks_recut"]["secrets"]["EXTRA"] = "${{ secrets.EXTRA }}"
c_m5d = copy.deepcopy(callee)
c_m5d["jobs"]["workspaces_luks_recut"]["permissions"] = "write-all"
expect_red("M5D_EXTRA_SEC", check_wiring(p_m5d, callee), "caller secrets must be exact mapping")
expect_red("M5E_JOB_PERMS", check_wiring(caller, c_m5d), "job permissions widened")

# M4: non-canonical valid callee (benign comment + name tweak) -> MUST pass
callee_nc = load_doc("# benign header comment\n" + recut_raw.replace("workspaces-luks-recut (called)", "workspaces-luks-recut (non-canonical)", 1))
e_m4 = check_wiring(caller, callee_nc)
record("M4_NONCANON", len(e_m4) == 0, "; ".join(e_m4))

for tag, ok, detail in results:
    print(f"{tag}={'PASS' if ok else 'FAIL'}|{detail}")
PY
)" || _G3_RC=$?
if [[ "$_G3_RC" -ne 0 || -z "$_G3_OUT" ]]; then
  fail "Guard 3: python3 harness exited rc=$_G3_RC"
fi
while IFS='|' read -r _g3_kv _g3_detail; do
  [[ -z "$_g3_kv" ]] && continue
  if [[ "$_g3_kv" == *=PASS ]]; then
    pass
  else
    fail "Guard 3 (${_g3_kv%%=*}): ${_g3_detail}"
  fi
done <<<"$_G3_OUT"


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
if [[ "$_ran" -lt 54 ]]; then
  fails=$((fails + 1))
  printf '  FAIL ANTI-VACUITY: only %s assertions ran, floor is 54. Arms were deleted, skipped, or the suite exited early.\n' "$_ran"
else
  printf '  ok   anti-vacuity floor: %s assertions ran (floor 54)\n' "$_ran"
fi

echo ""
echo "workspaces-luks-recut-gate: ${passes} passed, ${fails} failed"
[[ "$fails" -eq 0 ]]
