#!/usr/bin/env bash
# lb-weight-gate.sh — the rebuilt ADR-068 §(c) / ADR-143 D3 serving-weight gate (named the anti-pooling gate before 2026-12-02; #6575 rebuild, #6459).
#
# PURE + FAIL-CLOSED + SHAPE-ONLY. Reads ONLY injected env (no Doppler/network calls). The one
# secret-sourced input, WORKSPACES_LUKS_CUTOVER_AT, reaches this script through exactly one seam:
# lb-weight-gate-with-marker.sh (#9358), which reads it from the dedicated Doppler config
# prd_workspaces_luks_marker and then exec()s this file. The deferred cutover orchestrator (its only
# intended caller) must invoke the wrapper, never this file directly; the wrapper's test carries a
# census that fails if any other script does. The remaining gate environment stays the orchestrator's.
#
# WHY THIS EXISTS. As of 2026-12-02, web-2 is a weight-0 member of the Soleur-account Cloudflare pool `web-1`
# (joined 2026-12-02T15:42:35Z, run 46917580092, #12983; an earlier membership on the legacy account ended
# 2026-11-18T16:23:52Z): health-checked, and at weight 0, which Cloudflare documents as no pool traffic
# (what weight 0 does not promise: ADR-068 addendum 2026-11-29). A request routed to web-2 before the
# ADR-068 Phase-3 flip hits the empty /workspaces (the sole copy is web-1's volume) = the "workspace-gone"
# single-user incident. The gate refuses a serving weight above 0, or serving-rotation membership, unless
# Conditions A and B hold; it does not refuse pool membership at weight 0. In this file "pooling" and
# "being pooled" mean putting web-2 into serving (weight above 0 or in rotation), never weight-0 membership.
# CALLERS (2026-12-02). The only live caller, through the wrapper, is cf-lb-overlay.yml ga-pool-update
# mode=serve, which always passes weight 1 and rotation web-1,web-2, so it never takes the PASS branch; the
# weight-0 join (ga-overlay, run 46917580092) and ga-pool-update mode=drain do not invoke this gate.
#
# THE #6575 DELETION FLAW, AND THE FIX (ADR-143 D3). The original gate REQUIRED web-2 in the
# SOLEUR_HOST_ROSTER as its FIRST assertion, so after web-2 retired (#6538) a *correct* config
# omitting web-2 could only ever FAIL — "a gate a correct configuration cannot pass is not a guard"
# — and it was deleted (2026-07-20, #6575). The fix is a POLARITY inversion via a serving-weight
# TOP-GUARD: the state a correct PRE-FLIP config is actually in (web-2 weight==0, NOT in the serving
# rotation) is the PASS branch, short-circuited FIRST, before any Condition A/B evaluation. The
# original Condition A (owner-side relay shape) + Condition B (git-data cut-over soak) are RETAINED
# verbatim but run ONLY when web-2 is put into serving (weight>0 OR in rotation) — exactly when
# the flip-authorization shape must hold. So a correct weight-0 config PASSES, and an illegal
# pre-flip serving weight FAILS: the definition of a real guard.
#
# SHAPE-ONLY. On the flip-authorization branch, success prints `requires_runtime_bind_probe=true` +
# a SHAPE-ONLY banner: it proves config-shape, NOT that any listener bound. The deferred orchestrator
# MUST satisfy a SEPARATE on-host runtime-bind probe (ADR-068 §(c)(3) /internal/readyz) before any
# weight flip. Exit 0 is NEVER weight-flip authorization by itself.
#
# The COMMITTED-CONFIG serving-weight assertion (dns.tf resolves to exactly one web-1 app record; the
# single tunnel connector is web-2's and carries management-plane ingress only, no app.soleur.ai weight;
# every cloudflare_load_balancer origin for web-2 is weighted 0 or by the gated web-2 weight variable, default 0 as of 2026-12-02) is
# Condition C in lb-weight-gate.test.sh — the regression guard over the committed tree, kept out of
# this env-driven runtime gate so the two never drift (ADR-143 D3 / CTO ruling 2b). SCOPE CAVEATS:
# (1) it covers only LITERAL committed HCL — it cannot observe a manual Cloudflare-dashboard LB-weight
# change or DNS repoint (runtime state). The LB exists since 2026-12-02 (#12983); a manual change to web-2's
# weight or the app DNS record is detected only by this stack's scheduled drift plan (scheduled-terraform-drift.yml),
# which reports into drift issue #10835, open since 2026-10-22, and nothing prevents the change, so "web-2
# serving weight/DNS managed only via Terraform" is still owed. (2) it runs in the
# `deploy-script-tests` CI job, which is currently ADVISORY (not in ruleset-ci-required.tf — a commit
# that raises web-2's weight reddens CI but does not BLOCK merge); promote it to required (#6480).
# Since web-2 joined the pool at weight 0, its weight is one variable away from serving, so this
# advisory window is no longer bounded by Phase 6.
#
#   Top-guard (ADR-143 D3): SOLEUR_WEB2_SERVING_WEIGHT (explicit integer ≥0; absent/non-int/negative
#     → FAIL CLOSED) + SOLEUR_SERVING_ROTATION (present, comma-set; absent → FAIL CLOSED). PASS iff
#     weight==0 AND web-2 ∉ rotation. Otherwise → Conditions A + B.
#   Condition A (owner-side relay config-shape): SOLEUR_PROXY_PEER_ALLOWLIST parses to non-empty set;
#     SOLEUR_HOST_ROSTER JSON object with web-2 present, every roster key a committed var.web_hosts
#     key at its committed private_ip (SOLEUR_WEB_HOSTS, #12910: the key resolveHostId() writes),
#     every rotation member in the roster, allowlist ⊆ roster addrs (outbound dial),
#     web-2 addr ∈ allowlist (inbound accept). The relay BIND is deliberately not checked here: it is a
#     literal in ci-deploy.sh, not a Doppler value. Bind/reachability evidence is the serve arm's
#     relay-evidence step (#12168), NOT this gate.
#   Condition B (cut-over config-shape): GIT_DATA_STORE_ENABLED=="true"; GIT_DATA_LUKS_CUTOVER_AT
#     AND WORKSPACES_LUKS_CUTOVER_AT (ADR-143 D3 coupling #2) each ISO-8601, parseable, ≥epoch, not
#     future, now-marker ≥ <soak>_SOAK_DAYS*86400. The WORKSPACES_LUKS marker is what keeps a web-2 whose
#     /workspaces is not attested LUKS-backed from being pooled: it is written only by the verify workflow's
#     web2_marker job after a real on-host probe and a soak (#9372, ADR-263).
#     THE SOAK FLOOR (#12849, ADR-263 2026-11-18 addendum). Both soaks are at least SOAK_FLOOR_DAYS (3) days.
#     GIT_DATA_LUKS_SOAK_DAYS / WORKSPACES_LUKS_SOAK_DAYS are a plain integer from 1 to 999: unset or empty means
#     the floor (3), 4..999 lengthens it, 1 and 2 refuse `*_soak_days_below_floor`, and anything else (0, a leading
#     zero read as octal, text, more than 3 digits) refuses `*_soak_days_invalid`. Values may only LENGTHEN the
#     soak: a `prd` value of 1 shortened the 3-day soak on 2026-11-18 (run 44304068922) and now refuses. The
#     3-digit cap also closes an older bypass: an unbounded value wrapped in bash arithmetic (200000000000000 *
#     86400 is negative), so the age check passed at once; 999 * 86400 cannot overflow.
#
# REFUSAL CONTRACT. `^gate_fail sub_condition=<id>$` on stderr is the only refusal contract a caller may parse.
#   The SOLEUR_SOAK_EVIDENCE line (also stderr; one per soak kind whose evaluation started, verdict=pass|fail) is
#   non-authoritative evidence: it self-reports the soak this run enforced (days, source, floor, marker time,
#   age, required seconds) so a shortened soak shows in the log without arithmetic. Its grammar lives ONCE, as
#   SOAK_EV_RE in scripts/lib/serve-soak-evidence.sh (the serve step's mirror and pass re-check read it).
set -euo pipefail

# The soak floor, days (#12849). A plain assignment, never a `:=` expansion: the value is not an input, and
# lb-weight-gate-with-marker.test.sh derives the wrapper's allowlist from what this file reads.
SOAK_FLOOR_DAYS=3

# The soak evidence record (#12849). EV_KIND is empty before B.2, so a refusal there (TOP, Condition A, B.1) or
# the standby pass emits no evidence line; after B.10 it stays `workspaces_luks` (no fail() follows it today - a
# fail() added after B.10 would print a second workspaces_luks line, which the serve step's re-check refuses). Initialised HERE, before any fail() can run: under `set -u` a
# fail() that read an unassigned EV_KIND would abort before printing its gate_fail line.
EV_KIND=
EV_DAYS=none
EV_SRC=none
EV_MARKER=none
EV_AGE=none
EV_REQ=none

# soak_ev <verdict> <sub_condition|none> — the evidence line for the kind being evaluated. Producer of the
# grammar SOAK_EV_RE in scripts/lib/serve-soak-evidence.sh (its one copy); every field is a validated token
# (host, an integer, an epoch-rebuilt timestamp or a fixed word), never raw environment text.
soak_ev() {
  printf 'SOLEUR_SOAK_EVIDENCE kind=%s host=%s soak_days=%s source=%s floor_days=%s marker_at=%s age_s=%s required_s=%s verdict=%s sub_condition=%s\n' \
    "$EV_KIND" "$HOST" "$EV_DAYS" "$EV_SRC" "$SOAK_FLOOR_DAYS" "$EV_MARKER" "$EV_AGE" "$EV_REQ" "$1" "$2" >&2
}

# soak_ev_reset <kind> <knob value> — start a kind's record; source=env when the knob is set and non-empty.
soak_ev_reset() {
  EV_KIND="$1"
  EV_DAYS=invalid
  EV_SRC=default
  if [[ -n "$2" ]]; then EV_SRC="env"; fi
  EV_MARKER=none
  EV_AGE=none
  EV_REQ=none
}

# soak_ev_marker <epoch> — the marker as printed: rebuilt from the epoch (Z form), never the raw text.
soak_ev_marker() {
  EV_MARKER="$(date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)" || EV_MARKER=unparseable
  if [[ ! "$EV_MARKER" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]; then EV_MARKER=unparseable; fi
  return 0
}

# --- Structured fail-closed exit ---------------------------------------------
fail() {
  # $1 = sub-condition id. Inside B.2-B.10 (EV_KIND set) the kind's evidence line (verdict=fail) comes first, so
  # every refusal there is covered by construction; the gate_fail line stays the contract.
  if [[ -n "$EV_KIND" ]]; then soak_ev fail "$1"; fi
  echo "gate_fail sub_condition=$1" >&2
  exit 1
}

# =============================================================================
# TOP-GUARD — web-2 serving-weight / rotation membership (ADR-143 D3 polarity fix)
# =============================================================================

# Weight: absent/empty → FAIL CLOSED (never default-0-PASS — a broken or renamed injection must not
# silently authorize standby, nor mask a real pooling; CTO ruling 2c.1). Only an explicit parsed
# integer ≥ 0 is accepted. The strict regex rejects "0.0"/"0x0"/"false"/" 0x" — anything non-integer.
WEIGHT="${SOLEUR_WEB2_SERVING_WEIGHT-}"
WEIGHT="${WEIGHT#"${WEIGHT%%[![:space:]]*}"}"   # ltrim
WEIGHT="${WEIGHT%"${WEIGHT##*[![:space:]]}"}"   # rtrim
[[ -n "$WEIGHT" ]] || fail "TOP_web2_weight_absent"
[[ "$WEIGHT" =~ ^-?[0-9]+$ ]] || fail "TOP_web2_weight_not_integer"
[[ "$WEIGHT" -ge 0 ]] || fail "TOP_web2_weight_negative"

# Gated host key (#9421 Part 2a, ADR-327): the var.web_hosts key whose pooling this run gates. The gate
# names no host itself, so any key at weight 0 gets the same standby branch and any key being pooled the
# same Conditions A + B. Absent/blank/malformed -> FAIL CLOSED (same reasoning as the weight above).
HOST="${SOLEUR_GATED_HOST-}"
[[ -n "$HOST" ]] || fail "TOP_gated_host_absent"
[[ "$HOST" =~ ^[a-z][a-z0-9-]{0,30}$ ]] || fail "TOP_gated_host_malformed"

# Rotation membership set: MUST be present (SET, even if the empty string = "no rotation"). An UNSET
# var → FAIL CLOSED (not assume-empty→PASS; CTO ruling 2c.2). `${VAR+set}` is non-empty iff VAR is
# set, so `-z` here is true ONLY when genuinely unset — distinct from an explicit empty "no rotation".
[[ -n "${SOLEUR_SERVING_ROTATION+set}" ]] || fail "TOP_serving_rotation_absent"
ROTATION_RAW="${SOLEUR_SERVING_ROTATION}"

# Parse the rotation set (comma-split, trim each, drop empties — parseProxyPeerAllowlist parity).
declare -A ROTATION_SET=()
parse_rotation() {
  local csv="${1-}" h
  local -a raw=()
  local IFS=','
  read -ra raw <<<"$csv"
  for h in "${raw[@]}"; do
    h="${h#"${h%%[![:space:]]*}"}"
    h="${h%"${h##*[![:space:]]}"}"
    [[ -n "$h" ]] && ROTATION_SET["$h"]=1
  done
  return 0   # force 0 so a trailing-empty token's `&&` does not abort under set -e
}
parse_rotation "$ROTATION_RAW"

web2_in_rotation=0
[[ -n "${ROTATION_SET[$HOST]-}" ]] && web2_in_rotation=1

# The PASS branch that fixes the #6575 flaw: web-2 weight==0 AND not in the serving rotation is the
# correct NON-SERVING state (a weight-0 pool member, or absent) — the state a correct pre-flip config is in. Short-
# circuit FIRST, before ANY Condition A/B evaluation, so a legitimately-absent flip-time roster/relay
# env can NEVER resurrect a can-only-fail path (CTO ruling 2b R5). A+B run only when web-2 is put into serving.
if [[ "$WEIGHT" -eq 0 && "$web2_in_rotation" -eq 0 ]]; then
  # Print the REAL parsed weight, never a hardcoded literal — on this branch it is provably 0, but a
  # hardcoded "serving_weight=0" would misreport if the branch condition is ever loosened (the exact
  # granularity trap that let a weight-term-dropped mutant read as standby; lb-weight-gate.test.sh 0i).
  echo "web2_standby=true serving_weight=${WEIGHT} not_in_rotation"
  echo "SHAPE-ONLY — NOT weight-flip authorization"
  exit 0
fi

# ---- web-2 IS being put into serving (weight>0 OR in the serving rotation). The flip-authorization shape
#      (Conditions A + B) MUST hold, else this is an illegal pre-flip serving weight → workspace-gone. ----

# =============================================================================
# Condition A — owner-side relay config-shape
# =============================================================================

# A.1 — RETIRED (CTO ruling, #12167 / #8211): the relay bind is NOT a gate input. SOLEUR_PROXY_BIND is not a
# Doppler value; the app container binds 0.0.0.0 via a literal in ci-deploy.sh (pinned by docker-run-tuple.py).
# A Doppler "declared intent" proved nothing (any non-empty string passed). This gate proves ONLY the
# weight/rotation shape and the cut-over config shape; it carries NO bind or reachability evidence. That evidence
# is the serve arm's relay-evidence step (#12168: relay_probe proxy_state=listening and relay_peer_probe
# result=ok from Better Stack), NOT this gate. The sub-condition ids A.2+ keep their numbers so the structured
# gate_fail contract does not shift.

# PARITY POINTER: the roster/allowlist parsing below intentionally MIRRORS (and is stricter than)
# the two TypeScript loaders it gates for:
#   - allowlist  ← session-proxy.ts  `parseProxyPeerAllowlist` (split ",", trim, drop empties)
#   - roster     ← host-roster.ts    `loadHostRoster`          (JSON object, string values), keyed by
#                  the verified var.web_hosts key host-identity.ts `resolveHostId()` returns (#12910)
# Keep the three in sync: a change to either loader's parse contract must be reflected here. The
# DIRECTIONS differ — the allowlist is the INBOUND accept set, the roster the OUTBOUND dial map — so
# this gate asserts BOTH containment directions (see A.3 below).

# A.2 — SOLEUR_PROXY_PEER_ALLOWLIST → non-empty set, parseProxyPeerAllowlist parity.
declare -a ALLOWLIST=()
parse_allowlist() {
  local csv="${1-}" p
  local -a raw=()
  local IFS=','
  read -ra raw <<<"$csv"
  for p in "${raw[@]}"; do
    p="${p#"${p%%[![:space:]]*}"}"   # ltrim
    p="${p%"${p##*[![:space:]]}"}"   # rtrim
    [[ -n "$p" ]] && ALLOWLIST+=("$p")
  done
  # Force a 0 return: when the LAST token is empty the `[[ -n "$p" ]] &&` above evaluates false,
  # which would otherwise be the function's exit status and — under `set -e` — abort HERE, before
  # the explicit `A_peer_allowlist_empty` fail() could emit its structured sub_condition line.
  return 0
}
parse_allowlist "${SOLEUR_PROXY_PEER_ALLOWLIST-}"
[[ "${#ALLOWLIST[@]}" -gt 0 ]] || fail "A_peer_allowlist_empty"

# A.3 — SOLEUR_HOST_ROSTER: loadHostRoster parity PLUS the fail-closed checks the loader lacks
#       (the loader silently returns {} on any of these).
ROSTER_RAW="${SOLEUR_HOST_ROSTER-}"
ROSTER_RAW="${ROSTER_RAW#"${ROSTER_RAW%%[![:space:]]*}"}"
ROSTER_RAW="${ROSTER_RAW%"${ROSTER_RAW##*[![:space:]]}"}"
[[ -n "$ROSTER_RAW" ]] || fail "A_host_roster_empty"

jq -e . >/dev/null 2>&1 <<<"$ROSTER_RAW" || fail "A_host_roster_invalid_json"
jq -e 'type == "object"' >/dev/null 2>&1 <<<"$ROSTER_RAW" || fail "A_host_roster_not_object"
jq -e 'all(.[]; type == "string" and test("\\S"))' >/dev/null 2>&1 <<<"$ROSTER_RAW" \
  || fail "A_host_roster_bad_value"
jq -e 'all(keys_unsorted[]; test("\\S"))' >/dev/null 2>&1 <<<"$ROSTER_RAW" \
  || fail "A_host_roster_blank_key"

# Duplicate top-level key? jq/JSON.parse silently keep last-wins; the raw stream emits every
# occurrence, so a total-vs-unique key count mismatch flags a dup.
ROSTER_KEYS=$(jq -cn --stream 'inputs | select(length == 2 and (.[0] | length == 1)) | .[0][0]' \
  <<<"$ROSTER_RAW" 2>/dev/null || true)
key_total=$(printf '%s\n' "$ROSTER_KEYS" | grep -c . || true)
key_uniq=$(printf '%s\n' "$ROSTER_KEYS" | sort -u | grep -c . || true)
[[ "$key_total" -eq "$key_uniq" ]] || fail "A_host_roster_duplicate_key"

# web-2 specifically present as a roster host_id.
jq -e --arg h "$HOST" 'has($h)' >/dev/null 2>&1 <<<"$ROSTER_RAW" || fail "A_web2_not_in_roster"

# #12910 — the RUNTIME shape. The roster is keyed by the lease's host_id, which resolveHostId()
# (host-identity.ts) makes the verified var.web_hosts key: a key the runtime never writes (an
# instance id like hetzner-<n>, a retired name) is a roster the router cannot read. SOLEUR_WEB_HOSTS
# is the committed var.web_hosts default as {key: private_ip}, derived from variables.tf by
# lb-weight-gate-with-marker.sh (the only producer). Checked over EVERY roster key, not only $HOST.
WEB_HOSTS_RAW="${SOLEUR_WEB_HOSTS-}"
jq -e 'type == "object" and length > 0 and all(.[]; type == "string" and length > 0)' \
  >/dev/null 2>&1 <<<"$WEB_HOSTS_RAW" || fail "A_web_hosts_absent"
# Slurped as [roster, web_hosts]: keys first (a key the runtime never writes), then exact
# {key, address} pairs (with every key known, any remaining difference is an address).
printf '%s\n%s\n' "$ROSTER_RAW" "$WEB_HOSTS_RAW" | jq -e -s '(.[0] | keys) - (.[1] | keys) == []' \
  >/dev/null 2>&1 || fail "A_roster_key_not_web_host"
printf '%s\n%s\n' "$ROSTER_RAW" "$WEB_HOSTS_RAW" | jq -e -s '(.[0] | to_entries) - (.[1] | to_entries) == []' \
  >/dev/null 2>&1 || fail "A_roster_addr_mismatch"
for member in "${!ROTATION_SET[@]}"; do
  jq -e --arg h "$member" 'has($h)' >/dev/null 2>&1 <<<"$ROSTER_RAW" || fail "A_rotation_member_not_in_roster"
done

# Allowlist peers ⊆ roster addresses (OUTBOUND-dial direction: every peer we accept must be reachable).
declare -A ROSTER_ADDRS=()
while IFS= read -r addr; do
  [[ -n "$addr" ]] && ROSTER_ADDRS["$addr"]=1
done < <(jq -r '.[]' <<<"$ROSTER_RAW")
for peer in "${ALLOWLIST[@]}"; do
  [[ -n "${ROSTER_ADDRS[$peer]-}" ]] || fail "A_allowlist_not_subset_of_roster"
done

# web-2's roster (dial) address ∈ allowlist (INBOUND accept) — the direction the subset check does
# NOT cover. roster={web-1,web-2}, allowlist={web-1 addr} PASSES the subset check yet web-1 would
# REJECT an inbound relay from web-2 (its addr ∉ allowlist) → post-flip mis-route → empty /workspaces.
declare -A ALLOWLIST_SET=()
for peer in "${ALLOWLIST[@]}"; do ALLOWLIST_SET["$peer"]=1; done
WEB2_ADDR=$(jq -r --arg h "$HOST" '.[$h]' <<<"$ROSTER_RAW")
[[ -n "${ALLOWLIST_SET[$WEB2_ADDR]-}" ]] || fail "A_web2_addr_not_in_allowlist"

# =============================================================================
# Condition B — git-data cut-over config-shape
# =============================================================================

# B.1 — feature flag on.
[[ "${GIT_DATA_STORE_ENABLED-}" == "true" ]] || fail "B_git_data_store_disabled"

# B.2 — soak-window days: unset/empty = SOAK_FLOOR_DAYS; a plain integer 1..999 (no leading zero: `010` would be
#       octal 8; at most 3 digits: a longer value wraps in $(( X * 86400 ))); never below the floor (values may only
#       lengthen the soak, #12849). The regex runs first, so no raw text reaches an arithmetic context.
soak_ev_reset git_data "${GIT_DATA_LUKS_SOAK_DAYS-}"
SOAK_DAYS="${GIT_DATA_LUKS_SOAK_DAYS:-$SOAK_FLOOR_DAYS}"
[[ "$SOAK_DAYS" =~ ^[1-9][0-9]{0,2}$ ]] || fail "B_luks_soak_days_invalid"
EV_DAYS="$SOAK_DAYS"
[[ "$SOAK_DAYS" -ge "$SOAK_FLOOR_DAYS" ]] || fail "B_luks_soak_days_below_floor"
EV_REQ=$(( SOAK_DAYS * 86400 ))

# B.3 — LUKS-cutover soak marker: present, ISO-8601-shaped, parseable.
MARKER="${GIT_DATA_LUKS_CUTOVER_AT-}"
MARKER="${MARKER#"${MARKER%%[![:space:]]*}"}"
MARKER="${MARKER%"${MARKER##*[![:space:]]}"}"
[[ -n "$MARKER" ]] || fail "B_luks_cutover_marker_absent"
EV_MARKER=unparseable

ISO_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}([T ][0-9]{2}:[0-9]{2}(:[0-9]{2})?(\.[0-9]+)?(Z|[+-][0-9]{2}:?[0-9]{2})?)?$'
[[ "$MARKER" =~ $ISO_RE ]] || fail "B_luks_cutover_marker_unparseable"

marker_epoch=$(date -u -d "$MARKER" +%s 2>/dev/null) || fail "B_luks_cutover_marker_unparseable"
[[ "$marker_epoch" =~ ^-?[0-9]+$ ]] || fail "B_luks_cutover_marker_unparseable"
soak_ev_marker "$marker_epoch"

# Pre-1970 marker → reject: a negative epoch is nonsensical for a cut-over that post-dates the
# git-data store, and `delta = now - negative` would make the soak trivially "elapsed".
[[ "$marker_epoch" -ge 0 ]] || fail "B_luks_cutover_marker_pre_epoch"

now_epoch=$(date -u +%s)
delta=$(( now_epoch - marker_epoch ))
EV_AGE="$delta"

# B.4 — future-dated marker → reject.
[[ "$delta" -ge 0 ]] || fail "B_luks_cutover_marker_future"

# B.5 — soak elapsed?
[[ "$delta" -ge "$EV_REQ" ]] || fail "B_luks_soak_not_elapsed"
soak_ev pass none

# --- B.6-B.10 — web-2 /workspaces LUKS-backed precondition (ADR-143 D3 coupling #2) -----------
# This is the fence that keeps a web-2 whose /workspaces is not attested LUKS-backed from being pooled: this
# branch reddens unless the marker is asserted. web-2's for_each volume (#9372, workspaces-luks.tf) holds no
# user data; the ONLY way user data reaches it is a flip, and a flip requires this marker. Same soak-marker
# shape as GIT_DATA_LUKS_CUTOVER_AT (the WORKSPACES_LUKS_CUTOVER_AT is an ISO-8601 key in the DEDICATED Doppler config
# prd_workspaces_luks_marker, written only by workspaces-luks-verify.yml's web2_marker job after a real
# on-host probe (ADR-263), kept while that probe stays GREEN and removed on a non-GREEN run;
# absent/malformed/future/soak-not-elapsed = not satisfied = fail-closed). The check is SHAPE-ONLY: it
# validates the ISO shape and soak age, not provenance (a value planted in the shared `prd` config shows
# through the branch config; ADR-263 records that). The marker is sourced by lb-weight-gate-with-marker.sh (#9358).
# The soak days follow B.2's rules exactly: default SOAK_FLOOR_DAYS, a plain integer 1..999, never below the floor.
soak_ev_reset workspaces_luks "${WORKSPACES_LUKS_SOAK_DAYS-}"
WS_SOAK_DAYS="${WORKSPACES_LUKS_SOAK_DAYS:-$SOAK_FLOOR_DAYS}"
[[ "$WS_SOAK_DAYS" =~ ^[1-9][0-9]{0,2}$ ]] || fail "B_workspaces_luks_soak_days_invalid"
EV_DAYS="$WS_SOAK_DAYS"
[[ "$WS_SOAK_DAYS" -ge "$SOAK_FLOOR_DAYS" ]] || fail "B_workspaces_luks_soak_days_below_floor"
EV_REQ=$(( WS_SOAK_DAYS * 86400 ))

WS_MARKER="${WORKSPACES_LUKS_CUTOVER_AT-}"
WS_MARKER="${WS_MARKER#"${WS_MARKER%%[![:space:]]*}"}"
WS_MARKER="${WS_MARKER%"${WS_MARKER##*[![:space:]]}"}"
[[ -n "$WS_MARKER" ]] || fail "B_workspaces_luks_marker_absent"
# The marker is UNKEYED: its only writer probes one host, so it attests that host and no other. The seam
# names that host (WORKSPACES_LUKS_MARKER_HOST); pooling any OTHER key on it is refused, never inherited.
[[ "${WORKSPACES_LUKS_MARKER_HOST-}" == "$HOST" ]] || fail "B_workspaces_luks_marker_other_host"
EV_MARKER=unparseable
[[ "$WS_MARKER" =~ $ISO_RE ]] || fail "B_workspaces_luks_marker_unparseable"
ws_epoch=$(date -u -d "$WS_MARKER" +%s 2>/dev/null) || fail "B_workspaces_luks_marker_unparseable"
[[ "$ws_epoch" =~ ^-?[0-9]+$ ]] || fail "B_workspaces_luks_marker_unparseable"
soak_ev_marker "$ws_epoch"
[[ "$ws_epoch" -ge 0 ]] || fail "B_workspaces_luks_marker_pre_epoch"
ws_delta=$(( now_epoch - ws_epoch ))
EV_AGE="$ws_delta"
[[ "$ws_delta" -ge 0 ]] || fail "B_workspaces_luks_marker_future"
[[ "$ws_delta" -ge "$EV_REQ" ]] || fail "B_workspaces_luks_soak_not_elapsed"
soak_ev pass none

# =============================================================================
# SUCCESS — serving requested AND both flip-authorization conditions' shape holds. SHAPE-ONLY;
# NOT weight authorization (the orchestrator's separate on-host runtime-bind probe is still required).
# =============================================================================
echo "requires_runtime_bind_probe=true"
echo "SHAPE-ONLY — NOT weight-flip authorization"
exit 0
