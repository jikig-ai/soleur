#!/usr/bin/env bash
# Tests for keyward-custody-audit.sh against synthesized API fixtures, a live
# path through a fake `curl` on PATH (pagination, argv shape, refusals), and the
# CI-only checks on keyward-custody-names.json (canonical form, custody floor,
# the groups keyward-mint.js and infra/tokens.tf mint).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AUDIT="$HERE/keyward-custody-audit.sh"
NAMES="$HERE/keyward-custody-names.json"
MINT="$HERE/keyward-mint.js"
TOKENS_TF="$HERE/../infra/tokens.tf"
README="$HERE/../README.md"
ACCT=0123456789abcdef0123456789abcdef
pass=0
fail=0
ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$*"; }
bad() { fail=$((fail + 1)); printf 'FAIL %s\n' "$*"; }

ok "self-test pass branch"
bad "self-test fail branch (expected)"
if [[ "$pass" -ne 1 || "$fail" -ne 1 ]]; then printf 'instrument broken\n'; exit 1; fi
pass=0
fail=0

T="$(mktemp -d -t soleur-run.custody.XXXXXXXX)"
trap 'rm -rf "$T"' EXIT

# tok <id> <status> <group-name>...   (status "-" omits the field)
tok() {
  local id="$1" st="$2"; shift 2
  jq -nc --arg id "$id" --arg st "$st" --args '{id:$id, name:("tok-"+$id),
    policies:[{effect:"allow", permission_groups:[$ARGS.positional[] | {id:"g", name:.}]}]}
    + (if $st == "-" then {} else {status:$st} end)' "$@"
}
# mem <id> <email> <role> [status]     (status "-" omits the field)
mem() {
  jq -nc --arg id "$1" --arg em "$2" --arg role "$3" --arg st "${4:-accepted}" \
    '{id:$id, user:{email:$em}, roles:[{name:$role}]} + (if $st == "-" then {} else {status:$st} end)'
}
# pmem <id> <email> <access> <permission-group-name>   (role-less member granted by a policy)
pmem() {
  jq -nc --arg id "$1" --arg em "$2" --arg acc "$3" --arg pg "$4" \
    '{id:$id, status:"accepted", user:{email:$em}, roles:[{name:"Billing Read"}],
      policies:[{access:$acc, permission_groups:[{id:"pg", name:$pg}], resource_groups:[]}]}'
}
# ugroup <id> <access> <permission-group-name>
ugroup() {
  jq -nc --arg id "$1" --arg acc "$2" --arg pg "$3" \
    '{id:$id, name:("group-"+$id), status:"V", policies:[{access:$acc, permission_groups:[{id:"pg", name:$pg}]}]}'
}
# lst <name>... : a name listing (ids pg0, pg1, ...)
lst() { jq -nc --args '[$ARGS.positional | to_entries[] | {id: "pg\(.key)", name: .value}]' "$@"; }
# names_plus <namespace> <class> <name>... : the committed file with names added (a fixture names.json).
# Names used only by tests live here, never in the committed file.
names_plus() { local ns="$1" cl="$2"; shift 2; jq -c --arg ns "$ns" --arg cl "$cl" '.[$ns][$cl] += $ARGS.positional' "$NAMES" --args "$@"; }

# The default name listings: classified names the DEPLOY, WATCH and OWNER fixtures use, plus one
# IAM name. Holder names are left out on purpose, so an unknown holder name is held but unlisted
# and only the holder check can catch it.
BASE_TPG="$(lst 'Workers Scripts Write' 'Workers Routes Write' 'Workers Scripts Read')"
BASE_IPG="$(lst 'Account Settings Read')"

# case_ <name> <want-rc> <want-substring> <tokens-json-array> <members-json-array> [custodians]
# Env per call: UGROUPS (user groups array, default []), ALLOW (default "deploy1"), TPG and IPG
# (the tokens/permission_groups and iam/permission_groups listings, default the baselines),
# NAMES_JSON (a fixture names.json; unset reads the committed file), ALSO (more required
# substrings, one per line), NOT (forbidden substrings, one per line), GLOB (a pattern the whole
# output must match, for ordering).
case_() {
  local name="$1" want="$2" sub="$3" toks="$4" mems="$5" cust="${6:-}" d="$T/$1"
  mkdir -p "$d"
  printf '{"result":%s}' "$toks" >"$d/tokens.json"
  printf '{"result":%s}' "$mems" >"$d/members.json"
  printf '{"result":%s}' "${UGROUPS:-[]}" >"$d/user_groups.json"
  printf '{"result":%s}' "${TPG:-$BASE_TPG}" >"$d/token_permission_groups.json"
  printf '{"result":%s}' "${IPG:-$BASE_IPG}" >"$d/iam_permission_groups.json"
  if [[ -n "${NAMES_JSON:-}" ]]; then printf '%s\n' "$NAMES_JSON" >"$d/names.json"; fi
  printf '%s\n' "$cust" >"$d/custodians"
  local out rc=0 s miss=""
  out="$(env -u CF_AUDIT_TOKEN CF_ACCOUNT_ID=$ACCT KEYWARD_ALLOW_TOKEN_IDS="${ALLOW:-deploy1}" KEYWARD_CUSTODIANS_FILE="$d/custodians" \
    KEYWARD_AUDIT_FIXTURE_DIR="$d" bash "$AUDIT" 2>&1)" || rc=$?
  [[ "$out" == *"$sub"* ]] || miss+=" missing:[$sub]"
  while IFS= read -r s; do [[ -z "$s" || "$out" == *"$s"* ]] || miss+=" missing:[$s]"; done <<<"${ALSO:-}"
  while IFS= read -r s; do [[ -z "$s" || "$out" != *"$s"* ]] || miss+=" forbidden:[$s]"; done <<<"${NOT:-}"
  # shellcheck disable=SC2053  # GLOB is a pattern on purpose
  if [[ -n "${GLOB:-}" && "$out" != $GLOB ]]; then miss+=" order:[$GLOB]"; fi
  if [[ "$rc" -eq "$want" && -z "$miss" ]]; then ok "$name (rc=$rc)"; else bad "$name: rc=$rc want=$want$miss out=$out"; fi
}

OWNER="$(mem m-owner op@example.test 'Super Administrator - All Privileges')"
READER="$(mem m-ro ro@example.test 'Billing Read')"
DEPLOY="$(tok deploy1 active 'Workers Scripts Write' 'Workers Routes Write')"
WATCH="$(tok watch1 active 'Workers Scripts Read')"

# Instrument: case_ itself decides. One row that must pass (every check branch armed) and five
# that must fail, one per branch (a wrong want-rc; a missing substring; a missing ALSO line; a
# forbidden substring present; a GLOB that does not match), move the counters by 1 and 5.
p0=$pass f0=$fail
ALSO="scanned " NOT="FLAG " GLOB='*flags=0*' case_ selftest-case-pass 0 "flags=0" "[$DEPLOY,$WATCH]" "[$OWNER,$READER]" "m-owner"
case_ selftest-case-fail-rc 1 "flags=0" "[$DEPLOY,$WATCH]" "[$OWNER,$READER]" "m-owner" >/dev/null
case_ selftest-case-fail-sub 0 "Zz absent substring" "[$DEPLOY,$WATCH]" "[$OWNER,$READER]" "m-owner" >/dev/null
ALSO=$'scanned \nZz absent line' case_ selftest-case-fail-also 0 "flags=0" "[$DEPLOY,$WATCH]" "[$OWNER,$READER]" "m-owner" >/dev/null
NOT="flags=0" case_ selftest-case-fail-not 0 "scanned " "[$DEPLOY,$WATCH]" "[$OWNER,$READER]" "m-owner" >/dev/null
GLOB='*flags=0*Zz absent*' case_ selftest-case-fail-glob 0 "flags=0" "[$DEPLOY,$WATCH]" "[$OWNER,$READER]" "m-owner" >/dev/null
if [[ $((pass - p0)) -ne 1 || $((fail - f0)) -ne 5 ]]; then printf 'instrument broken: case_ moved pass by %s, fail by %s\n' "$((pass - p0))" "$((fail - f0))"; exit 1; fi
pass=$p0
fail=$f0

case_ clean 0 "flags=0" "[$DEPLOY,$WATCH]" "[$OWNER,$READER]" "m-owner"
case_ custodian-by-email 0 'ok   member "m-owner": named custodian' "[$DEPLOY]" "[$OWNER]" "OP@example.test"
case_ ci-token-workers-edit 1 "FLAG token \"ci1\"" "[$DEPLOY,$(tok ci1 active 'Workers Scripts Write')]" "[$OWNER]" "m-owner"
case_ token-minter 1 "Account API Tokens Write" "[$DEPLOY,$(tok mint9 active 'Account API Tokens Write')]" "[$OWNER]" "m-owner"
case_ pages-edit 1 "Pages Write" "[$DEPLOY,$(tok pg1 active 'Pages Write')]" "[$OWNER]" "m-owner"
case_ dns-edit 1 "DNS Write" "[$DEPLOY,$(tok dns1 active 'DNS Write')]" "[$OWNER]" "m-owner"
# Groups that edit or watch the Worker without "Write" in the name (Workers Admin/Editor and
# friends, measured in the live listing), and the custody floor's telemetry and request-path
# groups: each flags a non-allowed token holder (Guard 3, behavioural row).
for g in 'Workers Editor' 'Workers Admin' 'Individual Workers Admin' 'Individual Workers Editor' \
  'Workers Namespace Admin' 'Workers Namespace Editor' 'Workers CI Write' 'Workers Tail Read' \
  'Observability Write' 'Workers Observability Write' 'Logs Write' 'Snippets Write' \
  'Workers CI Read' 'AI Gateway Read' 'Observability Read' 'Workers Metadata Read-Only' 'Zero Trust: PII Read' \
  'Cloudflare Tunnel Read' 'Load Balancer' 'Domain DNS'; do
  case_ "token-${g// /-}" 1 "FLAG token \"x1\" (\"tok-x1\"): $g" "[$DEPLOY,$(tok x1 active "$g")]" "[$OWNER]" "m-owner"
done
for r in 'Developer Platform Admin' 'Developer Platform Editor' 'Workers Editor' 'Domain DNS' 'Email Security Reporting' 'Turnstile Read'; do
  case_ "member-role-${r// /-}" 1 "FLAG member \"m-3\"" "[$DEPLOY]" "[$OWNER,$(mem m-3 three@example.test "$r")]" "m-owner"
done
NAMES_JSON="$(names_plus roles safe 'Developer Platform Content Read-Only')" \
  case_ workers-read-groups-not-flagged 0 "flags=0" "[$DEPLOY,$(tok r1 active 'Workers Scripts Read' 'Workers Routes Read')]" "[$OWNER,$(mem m-4 four@example.test 'Developer Platform Content Read-Only')]" "m-owner"
case_ watch-token-and-minimal-member-not-flagged 0 "flags=0" "[$DEPLOY,$(tok w2 active 'Workers Scripts Read' 'Pages Read' 'Account Settings Read')]" "[$OWNER,$(mem m-min min@example.test 'Minimal Account Access')]" "m-owner"
case_ disabled-token-ignored 0 "flags=0" "[$DEPLOY,$(tok old1 disabled 'Workers Scripts Write')]" "[$OWNER]" "m-owner"
ALLOW="deploy1 minter1" case_ allowed-minter 0 'ok   token "minter1" ("tok-minter1"): allowed holder' "[$DEPLOY,$(tok minter1 active 'Account API Tokens Write')]" "[$OWNER]" "m-owner"
case_ uncustodied-admin 1 "FLAG member \"m-owner\"" "[$DEPLOY]" "[$OWNER]" ""
case_ second-admin 1 "FLAG member \"m-2\"" "[$DEPLOY]" "[$OWNER,$(mem m-2 two@example.test 'Administrator')]" "m-owner"
case_ empty-members-is-blind 2 "members list is empty" "[$DEPLOY]" "[]" "m-owner"
case_ readonly-member 0 "flags=0" "[$DEPLOY]" "[$OWNER,$READER]" "m-owner"

# --- names must parse, or the audit cannot measure (exit 2, never 0) ---------------
NAMELESS_PG='{"id":"odd1","name":"odd","status":"active","policies":[{"effect":"allow","permission_groups":[{"id":"g"}]}]}'
case_ nameless-permission-group-blind 2 "without a name" "[$DEPLOY,$NAMELESS_PG,$(tok ci9 active 'Workers Scripts Write')]" "[$OWNER]" "m-owner"
case_ nameless-role-blind 2 "without a name" "[$DEPLOY]" "[$OWNER,{\"id\":\"m-n\",\"status\":\"accepted\",\"user\":{\"email\":\"n@example.test\"},\"roles\":[{\"id\":\"r\"}]}]" "m-owner"
NAMELESS_TOK='{"id":"ci9","status":"active","policies":[{"effect":"allow","permission_groups":[{"id":"g","name":"Workers Scripts Write"}]}]}'
case_ nameless-token-flagged 1 "FLAG token \"ci9\"" "[$DEPLOY,$NAMELESS_TOK]" "[$OWNER]" "m-owner"
TAB_TOK='{"id":"ci8","name":"a\tb","status":"active","policies":[{"effect":"allow","permission_groups":[{"id":"g","name":"Workers Scripts Write"}]}]}'
case_ tab-in-token-name-flagged 1 'FLAG token "ci8" ("a\tb")' "[$DEPLOY,$TAB_TOK]" "[$OWNER]" "m-owner"
case_ holder-permission-groups-null-blind 2 "has no permission_groups array" "[$DEPLOY,{\"id\":\"n1\",\"status\":\"active\",\"policies\":[{\"effect\":\"allow\",\"permission_groups\":null}]}]" "[$OWNER]" "m-owner"
case_ holder-permission-group-null-item-blind 2 "without a name" "[$DEPLOY,{\"id\":\"n2\",\"status\":\"active\",\"policies\":[{\"effect\":\"allow\",\"permission_groups\":[null]}]}]" "[$OWNER]" "m-owner"

# --- the allowed token ids prove the names were parsed -------------------------------
ALLOW="deploy1 ghost1" case_ allowed-token-absent-blind 2 "allowed token ghost1 is not in the token list" "[$DEPLOY]" "[$OWNER]" "m-owner"
ALLOW="deploy1 watch1" ALSO="carries no permission group classified custody" \
  case_ allowed-token-without-custody-blind 2 "allowed token watch1" "[$DEPLOY,$WATCH]" "[$OWNER]" "m-owner"

# --- statuses: only explicit inactive states are skipped -----------------------------
case_ empty-status-token-flagged 1 "FLAG token \"ci7\"" "[$DEPLOY,$(tok ci7 - 'Workers Scripts Write')]" "[$OWNER]" "m-owner"
case_ empty-status-member-flagged 1 "FLAG member \"m-3\"" "[$DEPLOY]" "[$OWNER,$(mem m-3 three@example.test 'Administrator' -)]" "m-owner"
case_ pending-admin-flagged 1 "FLAG member \"m-4\"" "[$DEPLOY]" "[$OWNER,$(mem m-4 four@example.test 'Administrator' pending)]" "m-owner"
case_ rejected-admin-skipped 0 "flags=0" "[$DEPLOY]" "[$OWNER,$(mem m-5 five@example.test 'Administrator' rejected)]" "m-owner"

# --- custodian matching ---------------------------------------------------------------
case_ empty-email-empty-custodians-flagged 1 "FLAG member \"m-6\"" "[$DEPLOY]" "[$(mem m-6 '' 'Administrator')]" $'\n   \n'
case_ empty-email-with-custodians-flagged 1 "FLAG member \"m-6\"" "[$DEPLOY]" "[$OWNER,$(mem m-6 '' 'Administrator')]" $'m-owner\n\n'

# --- names match exactly: a case variant is a different, unknown name (V1) ------------
case_ case-variant-role-unclassified 2 'unclassified roles name "Super Administrator - all privileges"' "[$DEPLOY]" "[$OWNER,$(mem m-7 seven@example.test 'Super Administrator - all privileges')]" "m-owner"
case_ case-variant-group-unclassified 2 'unclassified permission_groups name "workers scripts write"' "[$DEPLOY,$(tok ci6 active 'workers scripts write')]" "[$OWNER]" "m-owner"
case_ prefix-of-custody-name-unclassified 2 'unclassified permission_groups name "Workers" (seen in: token:"p1")' "[$DEPLOY,$(tok p1 active 'Workers')]" "[$OWNER]" "m-owner"
case_ suffixed-custody-name-unclassified 2 'unclassified permission_groups name "Workers Scripts Write (legacy)"' "[$DEPLOY,$(tok p2 active 'Workers Scripts Write (legacy)')]" "[$OWNER]" "m-owner"

# --- member policies (current RBAC) ----------------------------------------------------
case_ policy-member-administrator 1 "FLAG member \"m-8\"" "[$DEPLOY]" "[$OWNER,$(pmem m-8 eight@example.test allow 'Administrator')]" "m-owner"
case_ policy-member-domain-admin 1 "FLAG member \"m-9\"" "[$DEPLOY]" "[$OWNER,$(pmem m-9 nine@example.test allow 'Domain Administrator')]" "m-owner"
case_ policy-member-workers-write 1 "FLAG member \"m-10\"" "[$DEPLOY]" "[$OWNER,$(pmem m-10 ten@example.test allow 'Workers Scripts Write')]" "m-owner"
case_ policy-member-deny-not-flagged 0 "flags=0" "[$DEPLOY]" "[$OWNER,$(pmem m-11 eleven@example.test deny 'Administrator')]" "m-owner"
DENY_TOK="$(jq -nc '{id:"ci5", name:"deny", status:"active", policies:[{effect:"deny", permission_groups:[{id:"g", name:"Workers Scripts Write"}]}]}')"
case_ deny-effect-token-not-flagged 0 "flags=0" "[$DEPLOY,$DENY_TOK]" "[$OWNER]" "m-owner"
# A policy is deny only when every field present says deny: effect allow beside access deny is allow.
MIXED_TOK="$(jq -nc '{id:"ci15", name:"mixed", status:"active", policies:[{effect:"allow", access:"deny", permission_groups:[{id:"g", name:"Workers Scripts Write"}]}]}')"
case_ effect-allow-access-deny-token-flagged 1 'FLAG token "ci15" ("mixed"): Workers Scripts Write' "[$DEPLOY,$MIXED_TOK]" "[$OWNER]" "m-owner"
# The same conflict the other way round: effect deny beside access allow is allow too.
MIXED2_TOK="$(jq -nc '{id:"ci18", name:"mixed2", status:"active", policies:[{effect:"deny", access:"allow", permission_groups:[{id:"g", name:"Workers Scripts Write"}]}]}')"
case_ effect-deny-access-allow-token-flagged 1 'FLAG token "ci18" ("mixed2"): Workers Scripts Write' "[$DEPLOY,$MIXED2_TOK]" "[$OWNER]" "m-owner"
# A policy with neither effect nor access is allow, never deny (all() over no field is true).
NOEFF_TOK="$(jq -nc '{id:"ci16", name:"noeffect", status:"active", policies:[{permission_groups:[{id:"g", name:"Workers Scripts Write"}]}]}')"
case_ no-effect-no-access-token-flagged 1 'FLAG token "ci16" ("noeffect"): Workers Scripts Write' "[$DEPLOY,$NOEFF_TOK]" "[$OWNER]" "m-owner"
# The deny word is read case-insensitively: an upper-case DENY is deny.
UDENY_TOK="$(jq -nc '{id:"ci17", name:"udeny", status:"active", policies:[{effect:"DENY", permission_groups:[{id:"g", name:"Workers Scripts Write"}]}]}')"
NOT='FLAG token "ci17"' case_ upper-case-deny-token-not-flagged 0 "flags=0" "[$DEPLOY,$UDENY_TOK]" "[$OWNER]" "m-owner"
# Ids and emails are rendered with tojson: a newline in an email cannot forge a summary line.
# The escaped form (a literal backslash-n) is present only when the email is rendered with tojson.
ALSO='FLAG member "m-nl" ("x@y\nscanned tokens=9"): Administrator' \
  case_ newline-in-email-cannot-forge-a-line 1 "flags=1" "[$DEPLOY]" "[$OWNER,$(mem m-nl $'x@y\nscanned tokens=9' 'Administrator')]" "m-owner"
# Live shape: iam/permission_groups and member policies carry role-style names, classified in
# permission_groups with their role class (RV2).
IPG="$(lst 'Account Settings Read' 'Load Balancer' 'Administrator Read Only' 'Billing Read')" \
  case_ role-style-policy-names-known 0 "flags=0" "[$DEPLOY]" "[$OWNER,$(pmem m-30 t30@example.test allow 'Load Balancer'),$(pmem m-31 t31@example.test allow 'Billing Read')]" $'m-owner\nm-30'
IPG="$(lst 'Account Settings Read' 'Load Balancer' 'Administrator Read Only')" \
  case_ role-style-custody-policy-name-flagged 1 'FLAG member "m-32" ("t32@example.test"): Administrator Read Only' "[$DEPLOY]" "[$OWNER,$(pmem m-32 t32@example.test allow 'Administrator Read Only')]" "m-owner"

# --- account user groups ---------------------------------------------------------------
UGROUPS="[$(ugroup ug1 allow 'Administrator')]" case_ user-group-admin-flagged 1 "FLAG group \"ug1\"" "[$DEPLOY]" "[$OWNER]" "m-owner"
UGROUPS="[$(ugroup ug2 allow 'Workers Scripts Write')]" case_ user-group-workers-flagged 1 "FLAG group \"ug2\"" "[$DEPLOY]" "[$OWNER]" "m-owner"
UGROUPS="[$(ugroup ug7 allow 'Workers Namespace Editor')]" case_ user-group-workers-namespace-flagged 1 'FLAG group "ug7" ("group-ug7"): Workers Namespace Editor' "[$DEPLOY]" "[$OWNER]" "m-owner"
UGROUPS="[$(ugroup ug3 deny 'Administrator'),$(ugroup ug4 allow 'Billing Read')]" \
  case_ user-group-harmless 0 "flags=0" "[$DEPLOY]" "[$OWNER]" "m-owner"
UGROUPS='[{"id":"ug5","name":"g","policies":[{"access":"allow","permission_groups":[{"id":"pg"}]}]}]' \
  case_ user-group-nameless-permission-group-blind 2 "without a name" "[$DEPLOY]" "[$OWNER]" "m-owner"

# --- a missing list is could-not-measure (exit 2), never "no grants" ----------------
case_ token-without-policies-blind 2 "token ci4 has no policies array" "[$DEPLOY,{\"id\":\"ci4\",\"name\":\"x\",\"status\":\"active\"}]" "[$OWNER]" "m-owner"
case_ token-policies-not-array-blind 2 "has no policies array" "[$DEPLOY,{\"id\":\"ci3\",\"status\":\"active\",\"policies\":{}}]" "[$OWNER]" "m-owner"
case_ policy-without-permission-groups-blind 2 "has no permission_groups array" "[$DEPLOY,{\"id\":\"ci2\",\"status\":\"active\",\"policies\":[{\"effect\":\"allow\"}]}]" "[$OWNER]" "m-owner"
case_ member-without-roles-or-policies-blind 2 "member m-12 has no roles array" "[$DEPLOY]" "[$OWNER,{\"id\":\"m-12\",\"status\":\"accepted\",\"user\":{\"email\":\"t@example.test\"}}]" "m-owner"
case_ member-null-roles-blind 2 "member m-13 has no roles array" "[$DEPLOY]" "[$OWNER,{\"id\":\"m-13\",\"status\":\"accepted\",\"roles\":null}]" "m-owner"
case_ member-null-policies-blind 2 "member m-14 has no policies array" "[$DEPLOY]" "[$OWNER,{\"id\":\"m-14\",\"status\":\"accepted\",\"roles\":[],\"policies\":null}]" "m-owner"
# A member needs a roles array, even beside policies (RV1); an empty one is fine.
case_ member-policies-without-roles-blind 2 "member m-17 has no roles array" "[$DEPLOY]" "[$OWNER,{\"id\":\"m-17\",\"status\":\"accepted\",\"policies\":[{\"access\":\"allow\",\"permission_groups\":[{\"id\":\"pg\",\"name\":\"Billing Read\"}]}]}]" "m-owner"
case_ member-policies-only-harmless 0 "flags=0" "[$DEPLOY]" "[$OWNER,{\"id\":\"m-15\",\"status\":\"accepted\",\"roles\":[],\"policies\":[{\"access\":\"allow\",\"permission_groups\":[{\"id\":\"pg\",\"name\":\"Billing Read\"}]}]}]" "m-owner"
case_ member-policies-only-flagged 1 "FLAG member \"m-16\"" "[$DEPLOY]" "[$OWNER,{\"id\":\"m-16\",\"status\":\"accepted\",\"roles\":[],\"policies\":[{\"access\":\"allow\",\"permission_groups\":[{\"id\":\"pg\",\"name\":\"Administrator\"}]}]}]" "m-owner"
UGROUPS='[{"id":"ug6","name":"g"}]' case_ user-group-without-policies-blind 2 "user group ug6 has no policies array" "[$DEPLOY]" "[$OWNER]" "m-owner"

# --- unknown names fail closed (Guard 1) ----------------------------------------------
# A name the file does not class, held by one holder site and in no listing: exit 2 naming it,
# its namespace and the holder, and no holder verdict at all.
U='Brand New Workers Thing Write'
UQ="\"$U\""
NOVERDICT=$'custody-audit: no holder verdict rendered\nadd each name to custody\na roles name is added to both roles and permission_groups with the same class (CI checks it)'
ALSO="$NOVERDICT" NOT=$'FLAG \nscanned ' case_ unknown-held-token 2 "unclassified permission_groups name $UQ (seen in: token:\"u1\")" "[$DEPLOY,$(tok u1 active "$U")]" "[$OWNER]" "m-owner"
ALSO="$NOVERDICT" case_ unknown-held-disabled-token 2 "unclassified permission_groups name $UQ (seen in: token:\"u2\")" "[$DEPLOY,$(tok u2 disabled "$U")]" "[$OWNER]" "m-owner"
ALSO="$NOVERDICT" case_ unknown-held-expired-token 2 "unclassified permission_groups name $UQ (seen in: token:\"u3\")" "[$DEPLOY,$(tok u3 expired "$U")]" "[$OWNER]" "m-owner"
ALSO="$NOVERDICT" case_ unknown-held-allowed-token 2 "unclassified permission_groups name $UQ (seen in: token:\"deploy1\" (allowed))" "[$(tok deploy1 active 'Workers Scripts Write' "$U")]" "[$OWNER]" "m-owner"
ALSO="$NOVERDICT" case_ unknown-member-role 2 'unclassified roles name "Brand New Role" (seen in: member:"m-20")' "[$DEPLOY]" "[$OWNER,$(mem m-20 t20@example.test 'Brand New Role')]" "m-owner"
ALSO="$NOVERDICT" case_ unknown-member-policy 2 "unclassified permission_groups name $UQ (seen in: member:\"m-21\")" "[$DEPLOY]" "[$OWNER,$(pmem m-21 t21@example.test allow "$U")]" "m-owner"
ALSO="$NOVERDICT" case_ unknown-custodian-member-policy 2 "unclassified permission_groups name $UQ (seen in: member:\"m-22\" (allowed))" "[$DEPLOY]" "[$OWNER,$(pmem m-22 t22@example.test allow "$U")]" $'m-owner\nm-22'
ALSO="$NOVERDICT" UGROUPS="[$(ugroup ug20 allow "$U")]" case_ unknown-user-group-policy 2 "unclassified permission_groups name $UQ (seen in: group:\"ug20\")" "[$DEPLOY]" "[$OWNER]" "m-owner"
ALSO="$NOVERDICT" case_ unknown-deny-policy 2 "unclassified permission_groups name $UQ (seen in: member:\"m-23\")" "[$DEPLOY]" "[$OWNER,$(pmem m-23 t23@example.test deny "$U")]" "m-owner"
# An unknown name no holder carries, in each listing, after a known one (not only .result[0]).
ALSO="$NOVERDICT" TPG="$(lst 'Workers Scripts Write' "$U")" \
  case_ unknown-unheld-token-listing 2 "unclassified permission_groups name $UQ (seen in: listing:tokens/permission_groups)" "[$DEPLOY]" "[$OWNER]" "m-owner"
ALSO="$NOVERDICT" IPG="$(lst 'Account Settings Read' "$U")" \
  case_ unknown-unheld-iam-listing 2 "unclassified permission_groups name $UQ (seen in: listing:iam/permission_groups)" "[$DEPLOY]" "[$OWNER]" "m-owner"
# One run names every unknown; one unknown on three holders is one line with every source.
ALSO='unclassified permission_groups name "Zz Two Write"' \
  case_ two-unknowns-both-named 2 'unclassified permission_groups name "Zz One Write"' "[$DEPLOY,$(tok u4 active 'Zz One Write' 'Zz Two Write')]" "[$OWNER]" "m-owner"
case_ one-unknown-three-holders 2 "unclassified permission_groups name $UQ (seen in: member:\"m-24\", token:\"deploy1\" (allowed), token:\"u5\")" \
  "[$(tok deploy1 active 'Workers Scripts Write' "$U"),$(tok u5 active "$U")]" "[$OWNER,$(pmem m-24 t24@example.test allow "$U")]" "m-owner"
# Unknowns are decided before any flag: no FLAG, stale or summary line beside an unknown. The
# control row is the same holders minus the unknown name.
NOT=$'FLAG \nscanned \nstale permission_groups:' \
  case_ unknown-beside-flagged-holder 2 "custody-audit: no holder verdict rendered" "[$DEPLOY,$(tok ci1 active 'Workers Scripts Write'),$(tok u6 active "$U")]" "[$OWNER]" "m-owner"
GLOB='*FLAG token "ci1"*stale permission_groups:*scanned *' \
  case_ unknown-beside-flagged-holder-control 1 "FLAG token \"ci1\"" "[$DEPLOY,$(tok ci1 active 'Workers Scripts Write')]" "[$OWNER]" "m-owner"
# The allowed-token proof runs after classification: an allowed token holding only an unknown group
# is reported as unclassified, not as unparsed; an absent allowed id is still named first.
ALLOW="deploy1 a7" NOT="names not parsed" \
  case_ allowed-token-only-unknown 2 "unclassified permission_groups name $UQ (seen in: token:\"a7\" (allowed))" "[$DEPLOY,$(tok a7 active "$U")]" "[$OWNER]" "m-owner"
ALLOW="deploy1 ghost2" case_ allowed-absent-beside-unknown 2 "allowed token ghost2 is not in the token list" "[$DEPLOY,$(tok u8 active "$U")]" "[$OWNER]" "m-owner"
# Roles and permission groups are separate namespaces.
NAMES_JSON="$(names_plus permission_groups safe 'Zz Pg Only Role')" \
  case_ role-classified-only-as-permission-group 2 'unclassified roles name "Zz Pg Only Role" (seen in: member:"m-25")' "[$DEPLOY]" "[$OWNER,$(mem m-25 t25@example.test 'Zz Pg Only Role')]" "m-owner"
NAMES_JSON="$(names_plus roles safe 'Zz Role Only')" \
  case_ role-name-in-a-token-policy 2 'unclassified permission_groups name "Zz Role Only" (seen in: token:"r9")' "[$DEPLOY,$(tok r9 active 'Zz Role Only')]" "[$OWNER]" "m-owner"
# Resource names are user-chosen labels, never classified.
RG_TOK='{"id":"r10","name":"rg","status":"active","policies":[{"effect":"allow","permission_groups":[{"id":"g","name":"Workers Scripts Read"}],"resources":{"Zz Unknown Resource":"*"}}]}'
RG_MEM='{"id":"m-26","status":"accepted","user":{"email":"rg@example.test"},"roles":[],"policies":[{"access":"allow","permission_groups":[{"id":"pg","name":"Workers Scripts Read"}],"resource_groups":[{"id":"rg","name":"Zz Unknown Resource Group"}]}]}'
UGROUPS='[{"id":"ug21","name":"g","policies":[{"access":"allow","permission_groups":[{"id":"pg","name":"Workers Scripts Read"}],"resource_groups":[{"id":"rg","name":"Zz Unknown Resource Group"}]}]}]' \
  case_ resource-names-ignored 0 "flags=0" "[$DEPLOY,$RG_TOK]" "[$OWNER,$RG_MEM]" "m-owner"
TPG='[{"id":"a1","name":"Workers Scripts Write"},{"id":"a2","name":"Workers Scripts Write"}]' \
  case_ one-name-listed-twice-under-two-ids 0 "flags=0" "[$DEPLOY]" "[$OWNER]" "m-owner"
case_ non-ascii-unknown-marked 2 '(non-ASCII)' "[$DEPLOY,$(tok na1 active $'Workers Scripts Write\xe2\x80\x8b')]" "[$OWNER]" "m-owner"
case_ control-char-unknown-marked 2 'unclassified permission_groups name "Zz Ctl\u0001Write" (seen in: token:"na2") (non-ASCII)' "[$DEPLOY,$(tok na2 active $'Zz Ctl\x01Write')]" "[$OWNER]" "m-owner"
case_ del-char-unknown-marked 2 '(seen in: token:"na3") (non-ASCII)' "[$DEPLOY,$(tok na3 active $'Zz Del\x7fWrite')]" "[$OWNER]" "m-owner"

# --- the two name listings must be readable: else a partial report and exit 2 --------
PARTIAL_T="custody-audit: partial report (listing tokens/permission_groups unreadable"
PARTIAL_I="custody-audit: partial report (listing iam/permission_groups unreadable"
ALSO="$PARTIAL_T" TPG='[]' case_ empty-token-listing-blind 2 "listing tokens/permission_groups is empty" "[$DEPLOY]" "[$OWNER]" "m-owner"
ALSO="$PARTIAL_I" IPG='[]' case_ empty-iam-listing-blind 2 "listing iam/permission_groups is empty" "[$DEPLOY]" "[$OWNER]" "m-owner"
ALSO="$PARTIAL_T" TPG='[{"id":"x9"}]' case_ nameless-token-listing-item-blind 2 'listing tokens/permission_groups item "x9" has no name' "[$DEPLOY]" "[$OWNER]" "m-owner"
ALSO="$PARTIAL_I" IPG='[{"id":"x8","name":""}]' case_ nameless-iam-listing-item-blind 2 'listing iam/permission_groups item "x8" has no name' "[$DEPLOY]" "[$OWNER]" "m-owner"
i=0
for item in null '"Workers Scripts Write"' 5; do
  i=$((i + 1))
  ALSO="$PARTIAL_T" TPG="[$item]" case_ "token-listing-item-not-object-$i" 2 "listing tokens/permission_groups item $item is not an object" "[$DEPLOY]" "[$OWNER]" "m-owner"
  ALSO="$PARTIAL_I" IPG="[$item]" case_ "iam-listing-item-not-object-$i" 2 "listing iam/permission_groups item $item is not an object" "[$DEPLOY]" "[$OWNER]" "m-owner"
done
# A partial report still names the unknowns the other listing and the holders carry.
ALSO=$'unclassified permission_groups name "Zz Held Write"\ncustody-audit: no holder verdict rendered' TPG='[]' \
  case_ partial-report-still-names-unknowns 2 "$PARTIAL_T" "[$DEPLOY,$(tok u10 active 'Zz Held Write')]" "[$OWNER]" "m-owner"

# --- stale names: one line on exit 0 and 1, never beside an unknown (fixture file) --
SMALL='{"source":"fixture","permission_groups":{"custody":["Workers Routes Write","Workers Scripts Write","Zz Stale Write"],"safe":["Account Settings Read","Workers Scripts Read"]},"roles":{"custody":["Super Administrator - All Privileges"],"safe":["Billing Read"]}}'
NAMES_JSON="$SMALL" ALSO="scanned tokens=2 members=2 user_groups=0 flags=0 stale=1" \
  case_ stale-name-one-line 0 'stale permission_groups: ["Zz Stale Write"]' "[$DEPLOY,$WATCH]" "[$OWNER,$READER]" "m-owner"
NAMES_JSON="$SMALL" TPG="$(lst 'Workers Scripts Write' 'Zz Stale Write')" NOT="stale permission_groups:" \
  case_ stale-none-when-listed 0 "flags=0 stale=0" "[$DEPLOY,$WATCH]" "[$OWNER,$READER]" "m-owner"
NAMES_JSON="$SMALL" GLOB='*FLAG token "ci1"*stale permission_groups: ?"Zz Stale Write"?*flags=1 stale=1*' \
  case_ stale-beside-a-flag 1 "FLAG token \"ci1\"" "[$DEPLOY,$(tok ci1 active 'Workers Scripts Write')]" "[$OWNER]" "m-owner"
NAMES_JSON="$SMALL" NOT=$'stale\nscanned ' \
  case_ stale-not-beside-an-unknown 2 "unclassified permission_groups name $UQ" "[$DEPLOY,$(tok u9 active "$U")]" "[$OWNER]" "m-owner"
# A roles name copied into permission_groups (RV2) is in no listing by design: never stale.
NAMES_JSON="$(jq -c '.permission_groups.custody -= ["Zz Stale Write"] | .permission_groups.custody += ["Super Administrator - All Privileges"]' <<<"$SMALL")" \
  NOT="stale permission_groups:" case_ role-copy-in-permission-groups-not-stale 0 "flags=0 stale=0" "[$DEPLOY,$WATCH]" "[$OWNER,$READER]" "m-owner"
# The same for a safe role: Billing Read copied into permission_groups.safe, in no listing, is not stale.
NAMES_JSON="$(jq -c '.permission_groups.custody -= ["Zz Stale Write"] | .permission_groups.safe = (.permission_groups.safe + ["Billing Read"] | sort)' <<<"$SMALL")" \
  NOT="stale permission_groups:" case_ safe-role-copy-in-permission-groups-not-stale 0 "flags=0 stale=0" "[$DEPLOY,$WATCH]" "[$OWNER,$READER]" "m-owner"

# --- a fixture run never holds a live credential --------------------------------------
rc=0; out="$(CF_AUDIT_TOKEN=tok-secret CF_ACCOUNT_ID=$ACCT KEYWARD_ALLOW_TOKEN_IDS=deploy1 KEYWARD_CUSTODIANS_FILE="$T/clean/custodians" \
  KEYWARD_AUDIT_FIXTURE_DIR="$T/clean" bash "$AUDIT" 2>&1)" || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"KEYWARD_AUDIT_FIXTURE_DIR and CF_AUDIT_TOKEN are both set"* && "$out" != *"scanned"* ]]; then
  ok "fixture dir beside a live token exits 2"
else bad "fixture dir beside a live token: rc=$rc out=$out"; fi

# Could-not-measure: a fixture without .result must exit 2, never 0.
mkdir -p "$T/broken" && echo '{}' >"$T/broken/tokens.json" && echo '{"result":[]}' >"$T/broken/members.json" && echo '{"result":[]}' >"$T/broken/user_groups.json"
printf '{"result":%s}' "$BASE_TPG" >"$T/broken/token_permission_groups.json"
printf '{"result":%s}' "$BASE_IPG" >"$T/broken/iam_permission_groups.json"
rc=0; out="$(env -u CF_AUDIT_TOKEN CF_ACCOUNT_ID=$ACCT KEYWARD_AUDIT_FIXTURE_DIR="$T/broken" bash "$AUDIT" 2>&1)" || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"fixture tokens.json has no .result array"* ]]; then ok "missing .result exits 2"; else bad "missing .result: rc=$rc out=$out"; fi
# A missing user-groups listing is could-not-measure, never skipped.
mkdir -p "$T/nogroups"
printf '{"result":[%s]}' "$DEPLOY" >"$T/nogroups/tokens.json"
printf '{"result":[%s]}' "$OWNER" >"$T/nogroups/members.json"
printf '{"result":%s}' "$BASE_TPG" >"$T/nogroups/token_permission_groups.json"
printf '{"result":%s}' "$BASE_IPG" >"$T/nogroups/iam_permission_groups.json"
printf 'm-owner\n' >"$T/nogroups/custodians"
rc=0; out="$(env -u CF_AUDIT_TOKEN CF_ACCOUNT_ID=$ACCT KEYWARD_ALLOW_TOKEN_IDS=deploy1 KEYWARD_CUSTODIANS_FILE="$T/nogroups/custodians" KEYWARD_AUDIT_FIXTURE_DIR="$T/nogroups" bash "$AUDIT" 2>&1)" || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"fixture user_groups.json has no .result array"* ]]; then ok "missing user_groups exits 2"; else bad "missing user_groups: rc=$rc out=$out"; fi

# --- the committed file (CI only: these checks never run in a deploy) ------------------
# canon_check <file>: prints the first defect and returns 1; silent and 0 when canonical. The
# canonical form is what `jq --indent 2` writes, so every classification PR diffs one line per
# name. Byte equality also rejects a duplicate key (jq keeps the last one silently).
canon_check() {
  local f="$1"
  jq -en '[inputs] | length == 1' "$f" >/dev/null 2>&1 || { echo "not exactly one JSON value"; return 1; }
  cmp -s <(jq --indent 2 . "$f") "$f" || { echo "not in the canonical jq --indent 2 form (or a duplicate key)"; return 1; }
  jq -e 'keys_unsorted == ["source", "permission_groups", "roles"]' "$f" >/dev/null 2>&1 || { echo "top-level keys are not exactly source, permission_groups, roles"; return 1; }
  jq -e '(.source | type) == "string" and (.source | length) > 0' "$f" >/dev/null 2>&1 || { echo "source is not a non-empty string"; return 1; }
  jq -e 'all(.permission_groups, .roles; keys_unsorted == ["custody", "safe"])' "$f" >/dev/null 2>&1 || { echo "a namespace's keys are not exactly custody, safe"; return 1; }
  jq -e 'all((.permission_groups, .roles)[]; . == unique)' "$f" >/dev/null 2>&1 || { echo "an array is not sorted and unique"; return 1; }
  jq -e 'all((.permission_groups, .roles)[][]; test("^[ -~]+$") and (test("^ | $") | not))' "$f" >/dev/null 2>&1 \
    || { echo "a name holds a character outside printable ASCII, or a leading or trailing space"; return 1; }
}
# The custody floor (Guard 3): every custody name in both namespaces, one "<namespace>|<name>" pair
# per line, sorted (LC_ALL=C), a snapshot of the committed file. Any custody-to-safe move or custody
# removal fails CI unless this array (and FLOOR_COUNT) changes in the same PR. A new custody name
# needs no edit here (the floor is a subset check); add it in the same PR to keep it pinned. A
# rename of a floor group adds the new name to custody in the file and swaps it in here; a floor
# name is never pruned for being stale. The ADR-341 amendment 2026-12-17 records that Cloudflare
# publishes no Durable Object storage group.
FLOOR=(
  "permission_groups|AI Gateway Edit"
  "permission_groups|AI Gateway Read"
  "permission_groups|AI Gateway Run"
  "permission_groups|API Gateway"
  "permission_groups|API Token Provisioning"
  "permission_groups|API Tokens Write"
  "permission_groups|Access: Apps Revoke"
  "permission_groups|Access: Apps Write"
  "permission_groups|Access: Apps and Policies Revoke"
  "permission_groups|Access: Apps and Policies Write"
  "permission_groups|Access: Audit Logs Read"
  "permission_groups|Access: Custom Pages Write"
  "permission_groups|Access: Device Posture Write"
  "permission_groups|Access: Groups Write"
  "permission_groups|Access: Identity Providers Write"
  "permission_groups|Access: Keys Write"
  "permission_groups|Access: Mutual TLS Certificates Write"
  "permission_groups|Access: Organizations Revoke"
  "permission_groups|Access: Organizations Write"
  "permission_groups|Access: Organizations, Identity Providers, and Groups Revoke"
  "permission_groups|Access: Organizations, Identity Providers, and Groups Write"
  "permission_groups|Access: Policies Write"
  "permission_groups|Access: Policy Test Write"
  "permission_groups|Access: Population Write"
  "permission_groups|Access: SCIM Logs Read"
  "permission_groups|Access: SSH Auditing Write"
  "permission_groups|Access: Service Tokens Write"
  "permission_groups|Access: Tags Write"
  "permission_groups|Access: Users Read"
  "permission_groups|Access: Users Write"
  "permission_groups|Account API Gateway Write"
  "permission_groups|Account API Tokens Write"
  "permission_groups|Account Analytics Read"
  "permission_groups|Account Custom Pages Write"
  "permission_groups|Account Firewall Access Rules Write"
  "permission_groups|Account Rule Lists Write"
  "permission_groups|Account Rulesets Write"
  "permission_groups|Account Security Center Insights Read"
  "permission_groups|Account Security Center Insights Write"
  "permission_groups|Account Settings Write"
  "permission_groups|Account WAF Write"
  "permission_groups|Account: SSL and Certificates Write"
  "permission_groups|Address Maps Write"
  "permission_groups|Administrator"
  "permission_groups|Administrator Read Only"
  "permission_groups|Analytics"
  "permission_groups|Analytics Read"
  "permission_groups|Application Security Reports Read"
  "permission_groups|Apps Write"
  "permission_groups|Audit Logs Viewer"
  "permission_groups|Billing Write"
  "permission_groups|Bot Management (Account-Wide)"
  "permission_groups|Bot Management Feedback Write"
  "permission_groups|Bot Management Write"
  "permission_groups|Brand Protection"
  "permission_groups|Cache Purge"
  "permission_groups|Cache Settings Write"
  "permission_groups|China Network Steering Write"
  "permission_groups|Cloud Connector Write"
  "permission_groups|Cloud Email Security: Read"
  "permission_groups|Cloud Email Security: Write"
  "permission_groups|Cloudchamber Admin"
  "permission_groups|Cloudchamber Admin Read Only"
  "permission_groups|Cloudchamber Read"
  "permission_groups|Cloudchamber Write"
  "permission_groups|Cloudflare Access"
  "permission_groups|Cloudflare CASB"
  "permission_groups|Cloudflare CASB Read"
  "permission_groups|Cloudflare CASB Write"
  "permission_groups|Cloudflare DEX"
  "permission_groups|Cloudflare DEX Read"
  "permission_groups|Cloudflare DEX Write"
  "permission_groups|Cloudflare Gateway"
  "permission_groups|Cloudflare Images"
  "permission_groups|Cloudflare One Connector: WARP Read"
  "permission_groups|Cloudflare One Connector: WARP Write"
  "permission_groups|Cloudflare One Connector: cloudflared Read"
  "permission_groups|Cloudflare One Connector: cloudflared Write"
  "permission_groups|Cloudflare One Connectors Read"
  "permission_groups|Cloudflare One Connectors Write"
  "permission_groups|Cloudflare One Networks Write"
  "permission_groups|Cloudflare Pages"
  "permission_groups|Cloudflare R2 Admin"
  "permission_groups|Cloudflare R2 Read"
  "permission_groups|Cloudflare Stream"
  "permission_groups|Cloudflare Tunnel Read"
  "permission_groups|Cloudflare Tunnel Write"
  "permission_groups|Cloudflare Workers Admin"
  "permission_groups|Cloudflare Zero Trust"
  "permission_groups|Cloudflare Zero Trust PII"
  "permission_groups|Cloudflare Zero Trust Read Only"
  "permission_groups|Cloudflare Zero Trust Reporting"
  "permission_groups|Cloudflare Zero Trust Secure DNS Locations Write"
  "permission_groups|Cloudforce One Admin"
  "permission_groups|Cloudforce One Write"
  "permission_groups|Config Settings Write"
  "permission_groups|Connectivity Directory Admin"
  "permission_groups|Connectivity Directory Bind"
  "permission_groups|Connectivity Directory Read"
  "permission_groups|Constellation Write"
  "permission_groups|Containers Read"
  "permission_groups|Containers Write"
  "permission_groups|Custom Errors Write"
  "permission_groups|Custom Pages Write"
  "permission_groups|D1 Read"
  "permission_groups|D1 Write"
  "permission_groups|DDoS Botnet Feed Write"
  "permission_groups|DDoS Protection Write"
  "permission_groups|DNS"
  "permission_groups|DNS Firewall Write"
  "permission_groups|DNS Write"
  "permission_groups|Developer Platform Admin"
  "permission_groups|Developer Platform Editor"
  "permission_groups|Domain API Gateway Write"
  "permission_groups|Domain Administrator"
  "permission_groups|Domain Administrator Read Only"
  "permission_groups|Domain DNS"
  "permission_groups|Domain Page Shield Read"
  "permission_groups|Domain Page Shield Write"
  "permission_groups|Dynamic URL Redirects Write"
  "permission_groups|Email Configuration Admin"
  "permission_groups|Email Integration Admin"
  "permission_groups|Email Routing Addresses Write"
  "permission_groups|Email Routing Rules Write"
  "permission_groups|Email Security Analyst"
  "permission_groups|Email Security DMARC Reports Read"
  "permission_groups|Email Security DMARC Reports Write"
  "permission_groups|Email Security Policy Admin"
  "permission_groups|Email Security Read only"
  "permission_groups|Email Security Reporting"
  "permission_groups|Firewall"
  "permission_groups|Firewall Services Write"
  "permission_groups|HTTP Applications"
  "permission_groups|HTTP DDoS Managed Ruleset Write"
  "permission_groups|Health Checks Write"
  "permission_groups|Hyperdrive Admin"
  "permission_groups|Hyperdrive Read"
  "permission_groups|Hyperdrive Read only"
  "permission_groups|Hyperdrive Write"
  "permission_groups|IOT Write"
  "permission_groups|IP Prefixes: BGP On Demand Write"
  "permission_groups|IP Prefixes: Write"
  "permission_groups|Images Read"
  "permission_groups|Images Write"
  "permission_groups|Individual Workers Admin"
  "permission_groups|Individual Workers Editor"
  "permission_groups|Integration Write"
  "permission_groups|Intel Write"
  "permission_groups|L4 DDoS Managed Ruleset Write"
  "permission_groups|Load Balancer"
  "permission_groups|Load Balancers Write"
  "permission_groups|Load Balancing: Monitors and Pools Write"
  "permission_groups|Log Share"
  "permission_groups|Log Share Reader"
  "permission_groups|Logs Read"
  "permission_groups|Logs Write"
  "permission_groups|Magic Firewall Packet Captures - Read PCAPs API"
  "permission_groups|Magic Firewall Packet Captures - Write PCAPs API"
  "permission_groups|Magic Firewall Write"
  "permission_groups|Magic Network Monitoring"
  "permission_groups|Magic Network Monitoring Admin"
  "permission_groups|Magic Network Monitoring Read"
  "permission_groups|Magic Network Monitoring Read-Only"
  "permission_groups|Magic Network Monitoring Write"
  "permission_groups|Magic Transit Write"
  "permission_groups|Managed headers Write"
  "permission_groups|Mass URL Redirects Write"
  "permission_groups|Memberships Write"
  "permission_groups|MoQ Write"
  "permission_groups|Network Services Write (Magic)"
  "permission_groups|Notifications Write"
  "permission_groups|Observability Read"
  "permission_groups|Observability Write"
  "permission_groups|Origin Write"
  "permission_groups|Page Rules Write"
  "permission_groups|Page Shield"
  "permission_groups|Page Shield Read"
  "permission_groups|Page Shield Write"
  "permission_groups|Pages Admin"
  "permission_groups|Pages Write"
  "permission_groups|Pipelines Read"
  "permission_groups|Pipelines Write"
  "permission_groups|Queues Read"
  "permission_groups|Queues Write"
  "permission_groups|Realtime"
  "permission_groups|Realtime Admin"
  "permission_groups|Realtime Write"
  "permission_groups|Response Compression Write"
  "permission_groups|Rule Policies Write"
  "permission_groups|SSL and Certificates Write"
  "permission_groups|SSL/TLS, Caching, Performance, Page Rules, and Customization"
  "permission_groups|Sanitize Write"
  "permission_groups|Secrets Store Admin"
  "permission_groups|Secrets Store Deployer"
  "permission_groups|Security Center Admin"
  "permission_groups|Security Center Read"
  "permission_groups|Snippets Write"
  "permission_groups|Stream Read"
  "permission_groups|Stream Write"
  "permission_groups|Super Administrator"
  "permission_groups|Super Administrator - All Privileges"
  "permission_groups|Transform Rules Write"
  "permission_groups|Trust and Safety"
  "permission_groups|Turnstile"
  "permission_groups|Turnstile Read"
  "permission_groups|Turnstile Write"
  "permission_groups|URL Scanner Write"
  "permission_groups|User API Tokens Write"
  "permission_groups|User Details Write"
  "permission_groups|Vectorize Admin"
  "permission_groups|Vectorize Read"
  "permission_groups|Vectorize Read only"
  "permission_groups|Vectorize Write"
  "permission_groups|Waiting Room Admin"
  "permission_groups|Waiting Rooms Write"
  "permission_groups|Web3 Hostnames Write"
  "permission_groups|Workers AI Write"
  "permission_groups|Workers Admin"
  "permission_groups|Workers Builds Configuration Write"
  "permission_groups|Workers CI Read"
  "permission_groups|Workers CI Write"
  "permission_groups|Workers Custom Domains Write"
  "permission_groups|Workers Editor"
  "permission_groups|Workers KV Storage Read"
  "permission_groups|Workers KV Storage Write"
  "permission_groups|Workers Metadata Read-Only"
  "permission_groups|Workers Namespace Admin"
  "permission_groups|Workers Namespace Editor"
  "permission_groups|Workers Observability Read"
  "permission_groups|Workers Observability Write"
  "permission_groups|Workers Platform (Read-only)"
  "permission_groups|Workers Platform Admin"
  "permission_groups|Workers R2 Storage Read"
  "permission_groups|Workers R2 Storage Write"
  "permission_groups|Workers Routes Write"
  "permission_groups|Workers Scripts Write"
  "permission_groups|Workers Tail Read"
  "permission_groups|Zaraz Admin"
  "permission_groups|Zaraz Edit"
  "permission_groups|Zaraz Write"
  "permission_groups|Zero Trust Account Lists Admin"
  "permission_groups|Zero Trust DNS Location Admin"
  "permission_groups|Zero Trust DNS Policies Admin"
  "permission_groups|Zero Trust Egress Policies Admin"
  "permission_groups|Zero Trust Gateway Firewall Policies Admin"
  "permission_groups|Zero Trust Gateway Policies Admin"
  "permission_groups|Zero Trust Gateway Policies Read"
  "permission_groups|Zero Trust Gateway Read Only"
  "permission_groups|Zero Trust HTTP Policies Admin"
  "permission_groups|Zero Trust Network Policies Admin"
  "permission_groups|Zero Trust Proxy Endpoints Admin"
  "permission_groups|Zero Trust Read"
  "permission_groups|Zero Trust Report"
  "permission_groups|Zero Trust Resolver Policies Admin"
  "permission_groups|Zero Trust Write"
  "permission_groups|Zero Trust: PII Read"
  "permission_groups|Zero Trust: Seats Write"
  "permission_groups|Zone Admin"
  "permission_groups|Zone Observability Read"
  "permission_groups|Zone Observability Write"
  "permission_groups|Zone Security Center Insights Read"
  "permission_groups|Zone Security Center Insights Write"
  "permission_groups|Zone Settings Write"
  "permission_groups|Zone Transform Rules Write"
  "permission_groups|Zone Versioning (Account-Wide)"
  "permission_groups|Zone Versioning Write"
  "permission_groups|Zone WAF Write"
  "permission_groups|Zone Write"
  "roles|API Gateway"
  "roles|API Token Provisioning"
  "roles|Administrator"
  "roles|Administrator Read Only"
  "roles|Analytics"
  "roles|Application Security Reports Read"
  "roles|Audit Logs Viewer"
  "roles|Bot Management (Account-Wide)"
  "roles|Brand Protection"
  "roles|Cache Purge"
  "roles|Cloudchamber Admin"
  "roles|Cloudchamber Admin Read Only"
  "roles|Cloudflare Access"
  "roles|Cloudflare CASB"
  "roles|Cloudflare CASB Read"
  "roles|Cloudflare DEX"
  "roles|Cloudflare Gateway"
  "roles|Cloudflare Images"
  "roles|Cloudflare Pages"
  "roles|Cloudflare R2 Admin"
  "roles|Cloudflare R2 Read"
  "roles|Cloudflare Stream"
  "roles|Cloudflare Workers Admin"
  "roles|Cloudflare Zero Trust"
  "roles|Cloudflare Zero Trust PII"
  "roles|Cloudflare Zero Trust Read Only"
  "roles|Cloudflare Zero Trust Reporting"
  "roles|Cloudflare Zero Trust Secure DNS Locations Write"
  "roles|Cloudforce One Admin"
  "roles|Connectivity Directory Admin"
  "roles|Connectivity Directory Bind"
  "roles|Connectivity Directory Read"
  "roles|DNS"
  "roles|Developer Platform Admin"
  "roles|Developer Platform Editor"
  "roles|Domain Administrator"
  "roles|Domain Administrator Read Only"
  "roles|Domain DNS"
  "roles|Email Configuration Admin"
  "roles|Email Integration Admin"
  "roles|Email Security Analyst"
  "roles|Email Security Policy Admin"
  "roles|Email Security Read only"
  "roles|Email Security Reporting"
  "roles|Firewall"
  "roles|HTTP Applications"
  "roles|Hyperdrive Admin"
  "roles|Hyperdrive Read only"
  "roles|Individual Workers Admin"
  "roles|Individual Workers Editor"
  "roles|Load Balancer"
  "roles|Log Share"
  "roles|Log Share Reader"
  "roles|Magic Network Monitoring"
  "roles|Magic Network Monitoring Admin"
  "roles|Magic Network Monitoring Read-Only"
  "roles|Network Services Write (Magic)"
  "roles|Page Shield"
  "roles|Page Shield Read"
  "roles|Pages Admin"
  "roles|Realtime"
  "roles|Realtime Admin"
  "roles|SSL/TLS, Caching, Performance, Page Rules, and Customization"
  "roles|Secrets Store Admin"
  "roles|Secrets Store Deployer"
  "roles|Security Center Admin"
  "roles|Security Center Read"
  "roles|Super Administrator"
  "roles|Super Administrator - All Privileges"
  "roles|Trust and Safety"
  "roles|Turnstile"
  "roles|Turnstile Read"
  "roles|Vectorize Admin"
  "roles|Vectorize Read only"
  "roles|Waiting Room Admin"
  "roles|Workers Admin"
  "roles|Workers Editor"
  "roles|Workers Namespace Admin"
  "roles|Workers Namespace Editor"
  "roles|Workers Platform (Read-only)"
  "roles|Workers Platform Admin"
  "roles|Zaraz Admin"
  "roles|Zaraz Edit"
  "roles|Zero Trust Account Lists Admin"
  "roles|Zero Trust DNS Location Admin"
  "roles|Zero Trust DNS Policies Admin"
  "roles|Zero Trust Egress Policies Admin"
  "roles|Zero Trust Gateway Firewall Policies Admin"
  "roles|Zero Trust Gateway Policies Admin"
  "roles|Zero Trust Gateway Policies Read"
  "roles|Zero Trust Gateway Read Only"
  "roles|Zero Trust HTTP Policies Admin"
  "roles|Zero Trust Network Policies Admin"
  "roles|Zero Trust Proxy Endpoints Admin"
  "roles|Zero Trust Resolver Policies Admin"
  "roles|Zone Admin"
  "roles|Zone Versioning (Account-Wide)"
)
FLOOR_COUNT=365
# Anti-vacuity for the floor itself, outside the helper it backstops: a truncated, reordered or
# duplicated array stops the suite.
#   floor_array_check <want-count> <pair>...: prints the defect and returns 1.
floor_array_check() {
  local want="$1"; shift
  [[ "$#" -eq "$want" ]] || { echo "the floor holds $# pairs (want $want)"; return 1; }
  printf '%s\n' "$@" | LC_ALL=C sort -cu 2>/dev/null || { echo "the floor is not sorted and unique"; return 1; }
}
if ! why="$(floor_array_check "$FLOOR_COUNT" "${FLOOR[@]}")"; then
  printf 'instrument broken: %s\n' "$why"
  exit 1
fi
# floor_check <file>: every floor pair is in its namespace's custody, in one jq call that prints
# every missing pair.
floor_check() {
  local f="$1" miss
  # shellcheck disable=SC2016  # jq program, not shell expansions
  miss="$(jq -r '. as $d | $ARGS.positional[] | index("|") as $i | .[:$i] as $ns | .[$i + 1:] as $n
    | select(($d[$ns].custody // []) | index([$n]) | not) | "[\($ns): \($n)]"' "$f" --args "${FLOOR[@]}")" \
    || { echo "could not read the file"; return 1; }
  [[ -z "$miss" ]] || { echo "floor pairs not in custody: ${miss//$'\n'/ }"; return 1; }
}
# The pre-#13783 deny patterns, frozen verbatim (the audit matched them case-insensitively). Every
# name in either namespace of the file that one of them matches must be custody in that namespace:
# a classification PR can never undo what the regex audit flagged.
OLD_DANGER='^(Workers Scripts|Account API Tokens|API Tokens|User API Tokens|Pages|Workers Routes|DNS|Zone|Workers Custom Domains|Account Settings|Workers Builds Configuration|Workers Tail|Workers CI) (Write|Edit)$'
OLD_DANGER_ROLE='^(Super Administrator - All Privileges|Administrator|Workers Admin|Workers Editor|Individual Workers Admin|Individual Workers Editor|Workers Namespace Admin|Workers Namespace Editor|Workers Platform Admin|Cloudflare Workers Admin|Developer Platform Admin|Developer Platform Editor|Cloudflare Pages|Pages Admin|DNS|Zone Admin|Domain Administrator|Domain DNS)$'
old_danger_check() {
  local f="$1" out
  # shellcheck disable=SC2016  # jq program, not shell expansions
  out="$(jq -c --arg d "$OLD_DANGER" --arg r "$OLD_DANGER_ROLE" '. as $f
    | [ ("permission_groups", "roles") as $ns | ($f[$ns].custody + $f[$ns].safe)[]
        | select(test($d; "i") or test($r; "i")) | {ns: $ns, name: .} ] as $m
    | {n: ($m | length), bad: [ $m[] | select(.name as $n | $f[.ns].custody | index([$n]) | not) | "\(.ns): \(.name)" ]}' "$f")" \
    || { echo "could not read the file"; return 1; }
  # Anti-vacuity: the old patterns match 12 permission groups and 18 roles (copied into both namespaces).
  [[ "$(jq -r '.n' <<<"$out")" -ge 48 ]] || { echo "the old deny patterns match only $(jq -r '.n' <<<"$out") names (want >= 48)"; return 1; }
  [[ "$(jq -c '.bad' <<<"$out")" == "[]" ]] || { echo "names the pre-#13783 deny patterns flagged are not custody: $(jq -c '.bad' <<<"$out")"; return 1; }
}
# Names the tests use and the committed file must not carry (R11), and no account id. Billing Read,
# the harmless role the fixtures hold, is a real role classified safe in both namespaces (RV2).
# Developer Platform Content Read-Only stays banned: it is not in Cloudflare's published roles list
# the file was captured from, so it is a fixture name.
placeholder_check() {
  local f="$1"
  # Read first, so a jq error below can only be a finding, never an unreadable file.
  jq -e 'type == "object"' "$f" >/dev/null 2>&1 || { echo "could not read the file as a JSON object"; return 1; }
  jq -e '[.permission_groups[][], .roles[][]] | all(. != "Developer Platform Content Read-Only" and (startswith("Zz ") | not) and (startswith("Brand New ") | not))' "$f" >/dev/null 2>&1 \
    || { echo "a test-only name is in the file"; return 1; }
  jq -e '.source | test("developers\\.cloudflare\\.com")' "$f" >/dev/null 2>&1 || { echo "source names no developers.cloudflare.com page"; return 1; }
  # Every key and string value, as the canonical JSON text: no 32-hex run (an account id).
  jq -e 'tojson | test("[0-9a-f]{32}") | not' "$f" >/dev/null 2>&1 || { echo "the file holds a 32-hex string (an account id?)"; return 1; }
}
# ns_agree_check <file>: RV2 copies every roles name into permission_groups, for the role-style
# names policies carry. A name in both namespaces has the same class in both, and every roles
# name is in permission_groups in its own class.
ns_agree_check() {
  local f="$1" bad miss
  bad="$(jq -c '. as $f | [($f.roles.custody[] | select(. as $n | $f.permission_groups.safe | index([$n]))),
    ($f.roles.safe[] | select(. as $n | $f.permission_groups.custody | index([$n])))]' "$f")" || { echo "could not read the file"; return 1; }
  [[ "$bad" == "[]" ]] || { echo "names classed differently in roles and permission_groups: $bad"; return 1; }
  miss="$(jq -c '(.roles.custody - .permission_groups.custody) + (.roles.safe - .permission_groups.safe)' "$f")" || { echo "could not read the file"; return 1; }
  [[ "$miss" == "[]" ]] || { echo "roles names not in permission_groups with the same class: $miss"; return 1; }
}
# token_groups_check <keyward-mint.js> <tokens.tf> <file>: every group keyward-mint.js mints
# (SHAPES) and the watch token's groups (the permission_groups_list data blocks in tokens.tf)
# are classified. A group whose name does not end in " Read" must be custody; a " Read" group may
# be either class (many Read groups are custody), so it need only be classified.
token_groups_check() {
  local mint="$1" tf="$2" f="$3" g cls miss="" groups tfg ng nt
  groups="$(sed -n '/const SHAPES = {/,/};/p' "$mint" | grep -o "'[^']*'" | tr -d "'")"
  tfg="$(awk '/^data "cloudflare_account_api_token_permission_groups_list"/ {b = 1} b && /^[[:space:]]*name[[:space:]]*=/ {print} /^}/ {b = 0}' "$tf" \
    | sed 's/^[^"]*"\(.*\)"[[:space:]]*$/\1/; s/%20/ /g')"
  ng="$(grep -c . <<<"$groups")"; nt="$(grep -c . <<<"$tfg")"
  [[ "$ng" -ge 5 && "$nt" -ge 2 ]] || { echo "fewer minted groups than expected (keyward-mint.js SHAPES: $ng, want >= 5; tokens.tf: $nt, want >= 2)"; return 1; }
  while IFS= read -r g; do
    [[ "$g" != *%* ]] || { miss+=" [undecoded: $g]"; continue; }
    cls="$(jq -r --arg n "$g" 'if any(.permission_groups.custody[]; . == $n) then "custody" elif any(.permission_groups.safe[]; . == $n) then "safe" else "none" end' "$f")"
    if [[ "$cls" == none ]]; then miss+=" [$g: unclassified]"
    elif [[ "$g" != *" Read" && "$cls" != custody ]]; then miss+=" [$g: $cls, want custody]"; fi
  done < <(printf '%s\n%s\n' "$groups" "$tfg" | sort -u)
  [[ -z "$miss" ]] || { echo "minted groups unclassified or misclassified:$miss"; return 1; }
}
# real_file_run <file> <label>: listings generated from the file (custody + safe), one member per
# role (custody roles named in custodians), only allowed holders: exit 0 with stale=0. With a
# wrong file every listed name would be unknown, so exit 0 proves this file was read. A stale
# variant drops one unheld name from both listings.
real_file_run() {
  local f="$1" label="$2" all mems cust drop
  all="$(jq -c '[(.permission_groups.custody + .permission_groups.safe) | to_entries[] | {id: "pg\(.key)", name: .value}]' "$f")"
  mems="$(jq -c '[(.roles.custody | to_entries[] | {id: "rc-\(.key)", status: "accepted", user: {email: ""}, roles: [{name: .value}]}),
    (.roles.safe | to_entries[] | {id: "rs-\(.key)", status: "accepted", user: {email: ""}, roles: [{name: .value}]})]' "$f")"
  cust="$(jq -r '.roles.custody | to_entries[] | "rc-\(.key)"' "$f")"
  NAMES_JSON="$(cat "$f")" TPG="$all" IPG="$all" ALSO="flags=0 stale=0" NOT="stale permission_groups:" \
    case_ "real-file-$label" 0 "scanned tokens=1" "[$DEPLOY]" "$mems" "$cust"
  # A roles name is never stale in permission_groups, so the dropped name is a permission group only.
  drop="$(jq -r '[(.permission_groups.safe - .roles.safe - .roles.custody)[] | select(. != "Workers Scripts Write" and . != "Workers Routes Write")][0]' "$f")"
  all="$(jq -c --arg d "$drop" 'map(select(.name != $d))' <<<"$all")"
  NAMES_JSON="$(cat "$f")" TPG="$all" IPG="$all" ALSO="flags=0 stale=1" \
    case_ "real-file-stale-$label" 0 "stale permission_groups: $(jq -cn --arg d "$drop" '[$d]')" "[$DEPLOY]" "$mems" "$cust"
}
# real_file_checks <file> <label>: every check the committed file must pass.
real_file_checks() {
  local f="$1" label="$2" c why
  for c in canon_check floor_check old_danger_check placeholder_check ns_agree_check; do
    if why="$("$c" "$f")"; then ok "$label: $c"; else bad "$label: $c: $why"; fi
  done
  if why="$(token_groups_check "$MINT" "$TOKENS_TF" "$f")"; then ok "$label: token_groups_check"; else bad "$label: token_groups_check: $why"; fi
  real_file_run "$f" "$label"
}
real_file_checks "$NAMES" committed
# A classification PR is JSON-only: a copy with a made-up name added by the README's own canonical
# command passes every check unchanged. The whole command is read from the README (flags, class and
# paths included; only the <exact name> placeholder is filled) and run in a scratch tree holding a
# copy of the file, so a README that drifts to another class, indent or path reddens here.
# shellcheck disable=SC2016  # backticks are the README's code span, not a command substitution
ADD_CMD="$(grep -F -- '--arg class' "$README" | head -1 | sed -n 's/^[^`]*`\(jq [^`]*\)`.*$/\1/p')"
mkdir -p "$T/readme/apps/keyward/bin" && cp "$NAMES" "$T/readme/apps/keyward/bin/keyward-custody-names.json"
if [[ "$ADD_CMD" == *'"<exact name>"'* ]] && (cd "$T/readme" && bash -c "${ADD_CMD//<exact name>/Imaginary Product Write}") 2>/dev/null \
  && jq -e 'any(.permission_groups.custody[]; . == "Imaginary Product Write")' "$T/readme/apps/keyward/bin/keyward-custody-names.json" >/dev/null; then
  ok "README canonical command adds a custody name"
  real_file_checks "$T/readme/apps/keyward/bin/keyward-custody-names.json" added
else bad "README canonical command: could not read or run it, or it did not add the name to permission_groups custody (cmd=$ADD_CMD)"; fi

# canon_check fails on each non-canonical copy.
canon_bad() {  # canon_bad <label> <jq-or-sed-made copy path> <want-substring>
  local why
  if why="$(canon_check "$2")"; then bad "canon_check accepted $1"; elif [[ "$why" == *"$3"* ]]; then ok "canon_check rejects $1"; else bad "canon_check $1: $why"; fi
}
jq --indent 2 '{permission_groups, source, roles}' "$NAMES" >"$T/c1.json"; canon_bad "reordered keys" "$T/c1.json" "top-level keys"
jq --indent 2 '.permission_groups.safe |= reverse' "$NAMES" >"$T/c2.json"; canon_bad "an unsorted array" "$T/c2.json" "sorted and unique"
jq --indent 2 '.roles.custody |= (. + [.[0]] | sort)' "$NAMES" >"$T/c3.json"; canon_bad "a duplicate name" "$T/c3.json" "sorted and unique"
jq --indent 2 '. + {extra: 1}' "$NAMES" >"$T/c4.json"; canon_bad "an extra top-level key" "$T/c4.json" "top-level keys"
jq --indent 2 '.source = ""' "$NAMES" >"$T/c5.json"; canon_bad "an empty source" "$T/c5.json" "source"
sed '0,/"source":/s//"source": "dup",\n  "source":/' "$NAMES" >"$T/c6.json"; canon_bad "a duplicate key" "$T/c6.json" "canonical"
cat "$NAMES" "$NAMES" >"$T/c7.json"; canon_bad "two JSON values" "$T/c7.json" "exactly one JSON value"
jq --indent 2 '.roles.safe |= (. + ["Zz Bell\u0007"] | sort)' "$NAMES" >"$T/c8.json"; canon_bad "a non-printable name" "$T/c8.json" "printable ASCII"
jq --indent 2 '.roles.safe |= (. + ["Zz Lookalike \u0410"] | sort)' "$NAMES" >"$T/c9.json"; canon_bad "a non-ASCII name" "$T/c9.json" "printable ASCII"
jq --indent 2 '.roles = {safe: .roles.safe, custody: .roles.custody}' "$NAMES" >"$T/c10.json"; canon_bad "a namespace's keys reordered" "$T/c10.json" "a namespace's keys"
jq --indent 2 '.permission_groups += {extra: []}' "$NAMES" >"$T/c11.json"; canon_bad "an extra namespace key" "$T/c11.json" "a namespace's keys"
jq --indent 2 '.roles.safe |= (. + ["Zz Trailing "] | sort)' "$NAMES" >"$T/c12.json"; canon_bad "a trailing space" "$T/c12.json" "trailing space"
jq --indent 2 '.roles.safe |= (. + [" Zz Leading"] | sort)' "$NAMES" >"$T/c13.json"; canon_bad "a leading space" "$T/c13.json" "leading or trailing space"
# placeholder_check and ns_agree_check fail on each bad copy (every copy is otherwise canonical).
check_bad() {  # check_bad <check> <label> <copy path> <want-substring>
  local why
  if why="$("$1" "$3")"; then bad "$1 accepted $2"; elif [[ "$why" == *"$4"* ]]; then ok "$1 rejects $2"; else bad "$1 $2: $why"; fi
}
jq --indent 2 '.roles.safe |= (. + ["Developer Platform Content Read-Only"] | sort)' "$NAMES" >"$T/p1.json"
check_bad placeholder_check "a test-only role name" "$T/p1.json" "test-only name"
jq --indent 2 '.permission_groups.custody |= (. + ["Zz Anything Write"] | sort)' "$NAMES" >"$T/p2.json"
check_bad placeholder_check "a Zz test name" "$T/p2.json" "test-only name"
jq --indent 2 '.permission_groups.custody |= (. + ["Brand New Anything Write"] | sort)' "$NAMES" >"$T/p6.json"
check_bad placeholder_check "a Brand New test name" "$T/p6.json" "test-only name"
jq --indent 2 '.source = "https://dash.cloudflare.com/profile/api-tokens"' "$NAMES" >"$T/p7.json"
check_bad placeholder_check "a cloudflare.com source that is not developers.cloudflare.com" "$T/p7.json" "developers.cloudflare.com"
check_bad placeholder_check "a missing file" "$T/p-missing.json" "could not read the file"
jq --indent 2 '.source = "Cloudflare documentation, no link"' "$NAMES" >"$T/p3.json"
check_bad placeholder_check "a source without developers.cloudflare.com" "$T/p3.json" "developers.cloudflare.com"
jq --indent 2 'del(.source)' "$NAMES" >"$T/p4.json"
check_bad placeholder_check "a missing source" "$T/p4.json" "developers.cloudflare.com"
jq --indent 2 --arg a "$ACCT" '.source += " account \($a)"' "$NAMES" >"$T/p5.json"
check_bad placeholder_check "a 32-hex account id" "$T/p5.json" "32-hex"
jq --indent 2 '.permission_groups.custody -= ["Load Balancer"] | .permission_groups.safe = (.permission_groups.safe + ["Load Balancer"] | sort)' "$NAMES" >"$T/n1.json"
check_bad ns_agree_check "a role classed differently in permission_groups" "$T/n1.json" 'classed differently in roles and permission_groups: ["Load Balancer"]'
# Each clause on its own: a custody role also in pg.safe; a safe role also in pg.custody; a role in neither class.
jq --indent 2 '.permission_groups.safe = (.permission_groups.safe + ["Load Balancer"] | sort)' "$NAMES" >"$T/n2.json"
check_bad ns_agree_check "a custody role copied into permission_groups.safe too" "$T/n2.json" 'classed differently in roles and permission_groups: ["Load Balancer"]'
jq --indent 2 '.permission_groups.custody = (.permission_groups.custody + ["Billing Read"] | sort)' "$NAMES" >"$T/n3.json"
check_bad ns_agree_check "a safe role copied into permission_groups.custody too" "$T/n3.json" 'classed differently in roles and permission_groups: ["Billing Read"]'
jq --indent 2 '.permission_groups.custody -= ["Load Balancer"]' "$NAMES" >"$T/n4.json"
check_bad ns_agree_check "a custody role missing from permission_groups" "$T/n4.json" 'roles names not in permission_groups with the same class: ["Load Balancer"]'
jq --indent 2 '.permission_groups.safe -= ["Billing Read"]' "$NAMES" >"$T/n5.json"
check_bad ns_agree_check "a safe role missing from permission_groups" "$T/n5.json" 'roles names not in permission_groups with the same class: ["Billing Read"]'
# Controls: the floor and token-group checks redden on a bad copy, naming the pair.
jq --indent 2 '.permission_groups.custody -= ["Workers Tail Read"] | .permission_groups.safe = (.permission_groups.safe + ["Workers Tail Read"] | sort)' "$NAMES" >"$T/f1.json"
if why="$(floor_check "$T/f1.json")"; then bad "floor_check accepted Workers Tail Read in safe"; elif [[ "$why" == *"[permission_groups: Workers Tail Read]"* ]]; then ok "floor_check rejects Workers Tail Read moved to safe"; else bad "floor_check: $why"; fi
# Every missing pair is named, a removal included: one RV3 read moved, one role and one group removed.
jq --indent 2 '.permission_groups.custody -= ["Observability Read", "Zero Trust Read"] | .permission_groups.safe = (.permission_groups.safe + ["Observability Read"] | sort) | .roles.custody -= ["Domain DNS"]' "$NAMES" >"$T/f2.json"
if why="$(floor_check "$T/f2.json")"; then bad "floor_check accepted three floor pairs gone"
elif [[ "$why" == "floor pairs not in custody: [permission_groups: Observability Read] [permission_groups: Zero Trust Read] [roles: Domain DNS]" ]]; then ok "floor_check names every missing pair"; else bad "floor_check f2: $why"; fi
jq --indent 2 '.permission_groups.custody -= ["Workers Custom Domains Write"] | .permission_groups.safe = (.permission_groups.safe + ["Workers Custom Domains Write"] | sort)' "$NAMES" >"$T/d1.json"
check_bad old_danger_check "a name the old DANGER pattern flagged, moved to safe" "$T/d1.json" '["permission_groups: Workers Custom Domains Write"]'
jq --indent 2 '.roles.custody -= ["Zone Admin"] | .roles.safe = (.roles.safe + ["Zone Admin"] | sort)' "$NAMES" >"$T/d2.json"
check_bad old_danger_check "a role the old DANGER_ROLE pattern flagged, moved to safe" "$T/d2.json" '["roles: Zone Admin"]'
# The old patterns matched case-insensitively: a case variant in safe is still a name they flagged.
jq --indent 2 '.permission_groups.safe = (.permission_groups.safe + ["workers scripts write"] | sort)' "$NAMES" >"$T/d3.json"
check_bad old_danger_check "a case variant of a name the old DANGER pattern flagged, in safe" "$T/d3.json" '["permission_groups: workers scripts write"]'
# The anti-vacuity bound bites at 47: drop matched names until exactly 47 remain.
# shellcheck disable=SC2016  # jq program, not shell expansions
jq --indent 2 --arg d "$OLD_DANGER" --arg r "$OLD_DANGER_ROLE" '. as $f
  | [ ("permission_groups", "roles") as $ns | ($f[$ns].custody + $f[$ns].safe)[]
      | select(test($d; "i") or test($r; "i")) | {ns: $ns, name: .} ] as $m
  | reduce $m[47:][] as $x ($f; .[$x.ns].custody -= [$x.name] | .[$x.ns].safe -= [$x.name])' "$NAMES" >"$T/d4.json"
check_bad old_danger_check "a file the old patterns match only 47 names in" "$T/d4.json" "match only 47 names (want >= 48)"
# The floor array guard fails on a duplicated pair and on a short array.
if why="$(floor_array_check "$((FLOOR_COUNT + 1))" "${FLOOR[0]}" "${FLOOR[@]}")"; then bad "floor_array_check accepted a duplicated pair"
elif [[ "$why" == "the floor is not sorted and unique" ]]; then ok "floor_array_check rejects a duplicated pair"; else bad "floor_array_check dup: $why"; fi
if why="$(floor_array_check "$FLOOR_COUNT" "${FLOOR[@]:1}")"; then bad "floor_array_check accepted a short array"
elif [[ "$why" == "the floor holds $((FLOOR_COUNT - 1)) pairs (want $FLOOR_COUNT)" ]]; then ok "floor_array_check rejects a short array"; else bad "floor_array_check short: $why"; fi
sed "s/'Account API Tokens Write'/'Account API Tokens Writer'/" "$MINT" >"$T/mint-renamed.js"
if why="$(token_groups_check "$T/mint-renamed.js" "$TOKENS_TF" "$NAMES")"; then bad "token_groups_check accepted a renamed mint group"; elif [[ "$why" == *"[Account API Tokens Writer: unclassified]"* ]]; then ok "token_groups_check rejects a renamed mint group"; else bad "token_groups_check: $why"; fi
sed "s/'Account Settings Read'/'Account Settingz Read'/" "$MINT" >"$T/mint-renamed-read.js"
if why="$(token_groups_check "$T/mint-renamed-read.js" "$TOKENS_TF" "$NAMES")"; then bad "token_groups_check accepted an unclassified minted Read group"
elif [[ "$why" == *"[Account Settingz Read: unclassified]"* && "$why" != *safe* ]]; then ok "token_groups_check rejects an unclassified minted Read group"; else bad "token_groups_check Read: $why"; fi
jq --indent 2 '.permission_groups.custody -= ["Workers Scripts Write"] | .permission_groups.safe = (.permission_groups.safe + ["Workers Scripts Write"] | sort)' "$NAMES" >"$T/t1.json"
if why="$(token_groups_check "$MINT" "$TOKENS_TF" "$T/t1.json")"; then bad "token_groups_check accepted a minted write group in safe"
elif [[ "$why" == *"[Workers Scripts Write: safe, want custody]"* ]]; then ok "token_groups_check rejects a minted write group in safe"; else bad "token_groups_check write in safe: $why"; fi

# --- live path: a fake curl that serves the listings ----------------------------------
# It accepts exactly the argv the audit sends and refuses anything else, so a
# changed flag, URL or auth header fails this row rather than passing silently.
FX="$T/live"
mkdir -p "$FX/bin"
cat >"$FX/bin/curl" <<'EOF'
#!/usr/bin/env bash
set -u
# Every call is logged before any check, so an empty log means no request at all.
printf '%s\n' "${@: -1}" >>"$FAKE_CURL_LOG"
# --disable must be first (it stops ~/.curlrc parsing) and --noproxy '*' keeps
# a proxy variable from redirecting the bearer (#7797).
if [[ $# -ne 12 || $1 != --disable || $2 != --noproxy || $3 != '*' || $4 != --proto || $5 != '=https' \
  || $6 != -sS || $7 != --fail-with-body || $8 != --max-time || $9 != 30 || ${10} != -H || ${11} != @* ]]; then
  echo "fake curl: unexpected args: $*" >&2; exit 99
fi
[[ "$(cat "${11#@}")" == "Authorization: Bearer $FAKE_CURL_TOKEN" ]] || { echo "fake curl: bad auth header" >&2; exit 98; }
# tokens/permission_groups is one unpaginated GET with no query string; the rest are paged.
one="https://api.cloudflare.com/client/v4/accounts/${FAKE_CURL_ACCT}/tokens/permission_groups"
re="^https://api\.cloudflare\.com/client/v4/accounts/${FAKE_CURL_ACCT}/(tokens|members|iam/user_groups|iam/permission_groups)\?per_page=50&page=([0-9]+)$"
if [[ ${12} == "$one" ]]; then stem=tokens_permission_groups; f="$FAKE_CURL_DIR/$stem.json"
elif [[ ${12} =~ $re ]]; then stem="${BASH_REMATCH[1]//\//_}"; f="$FAKE_CURL_DIR/$stem.${BASH_REMATCH[2]}.json"
else echo "fake curl: unexpected url ${12}" >&2; exit 97; fi
# Refusal mode: <stem>.refuse answers as Cloudflare does to a token without the read group.
if [[ -f "$FAKE_CURL_DIR/$stem.refuse" ]]; then
  printf '%s' '{"success":false,"errors":[{"code":9109,"message":"Unauthorized to access requested resource"}],"result":null}'; exit 22
fi
[[ -f $f ]] || { echo "fake curl: no fixture $f" >&2; exit 22; }
cat "$f"
EOF
chmod +x "$FX/bin/curl"
# page <result> <page> <total_pages> [total_count]: the count is left out when not given.
page() { jq -nc --argjson r "$1" --argjson p "$2" --argjson n "$3" --argjson c "${4:-null}" \
  '{success:true, errors:[], result:$r, result_info:({page:$p, total_pages:$n} + (if $c == null then {} else {total_count:$c} end))}'; }
page "[$DEPLOY,$WATCH]" 1 2 >"$FX/tokens.1.json"
page "[$(tok late1 active 'Workers Scripts Write')]" 2 2 >"$FX/tokens.2.json"
page "[$OWNER]" 1 1 >"$FX/members.1.json"
page "[]" 1 1 >"$FX/iam_user_groups.1.json"
printf 'm-owner\n' >"$FX/custodians"
# The live path reads the committed file, so its listings come from it: tokens/permission_groups
# as 60 entries in one answer with no result_info, iam/permission_groups over two pages.
LIVE_NAMES="$(jq -c '(.permission_groups.custody + .permission_groups.safe)[:60]' "$NAMES")"
LIVE_TPG="$(jq -c 'to_entries | map({id: "tg\(.key)", name: .value})' <<<"$LIVE_NAMES")"
LIVE_IPG="$(jq -c 'to_entries | map({id: "ig\(.key)", name: .value})' <<<"$LIVE_NAMES")"
live_names() {  # restore the default name listings
  jq -nc --argjson r "$LIVE_TPG" '{success:true, errors:[], result:$r}' >"$FX/tokens_permission_groups.json"
  page "$(jq -c '.[:50]' <<<"$LIVE_IPG")" 1 2 60 >"$FX/iam_permission_groups.1.json"
  page "$(jq -c '.[50:]' <<<"$LIVE_IPG")" 2 2 60 >"$FX/iam_permission_groups.2.json"
  rm -f "$FX"/*.refuse
}
live_names
live() {
  : >"$FX/log"
  PATH="$FX/bin:$PATH" FAKE_CURL_DIR="$FX" FAKE_CURL_LOG="$FX/log" FAKE_CURL_ACCT=$ACCT FAKE_CURL_TOKEN=tok-secret \
    CF_ACCOUNT_ID=$ACCT CF_AUDIT_TOKEN="${1:-tok-secret}" KEYWARD_ALLOW_TOKEN_IDS=deploy1 KEYWARD_CUSTODIANS_FILE="$FX/custodians" \
    bash "$AUDIT" 2>&1
}
TPG_URL="https://api.cloudflare.com/client/v4/accounts/$ACCT/tokens/permission_groups"
rc=0; out="$(live)" || rc=$?
if [[ "$rc" -eq 1 && "$out" == *"FLAG token \"late1\""* && "$(grep -c 'tokens?per_page=50&page=2$' "$FX/log")" -eq 1 \
  && "$(grep -cxF "$TPG_URL" "$FX/log")" -eq 1 && "$(grep -c 'tokens/permission_groups' "$FX/log")" -eq 1 \
  && "$(grep -c 'iam/permission_groups?per_page=50&page=2$' "$FX/log")" -eq 1 && "$out" != *"unexpected url"* && "$out" != *"partial report"* ]]; then
  ok "live path reads page 2 of tokens, both name listings once each, tokens/permission_groups with no query (rc=$rc)"
else
  bad "live path page 2: rc=$rc out=$out log=$(cat "$FX/log")"
fi
# Instrument: the fake refuses a query string on tokens/permission_groups, so the row above
# proves the audit sent none.
printf 'Authorization: Bearer tok-secret\n' >"$FX/hdr"
rc=0; out="$(FAKE_CURL_DIR="$FX" FAKE_CURL_LOG="$FX/log.instr" FAKE_CURL_ACCT=$ACCT FAKE_CURL_TOKEN=tok-secret "$FX/bin/curl" \
  --disable --noproxy '*' --proto '=https' -sS --fail-with-body --max-time 30 -H "@$FX/hdr" "$TPG_URL?per_page=50&page=1" 2>&1)" || rc=$?
if [[ "$rc" -ne 0 && "$out" == *"fake curl: unexpected url"* ]]; then ok "instrument: the fake refuses a query string on tokens/permission_groups"; else bad "instrument: rc=$rc out=$out"; fi
rc=0; out="$(live wrong-token)" || rc=$?
# The fake's own refusal names the check that fired: only the auth header may.
if [[ "$rc" -eq 2 && "$out" == *"fake curl: bad auth header"* && "$out" != *"unexpected args"* && "$out" != *"unexpected url"* ]]; then
  ok "live path: a wrong token is refused by the auth check and exits 2"
else bad "live path wrong token: rc=$rc out=$out"; fi
rc=0; out="$(PATH="$FX/bin:$PATH" FAKE_CURL_DIR="$FX" FAKE_CURL_LOG="$FX/log" FAKE_CURL_ACCT=$ACCT FAKE_CURL_TOKEN=tok-secret \
  CF_ACCOUNT_ID=$ACCT KEYWARD_ALLOW_TOKEN_IDS=deploy1 KEYWARD_CUSTODIANS_FILE="$FX/custodians" env -u CF_AUDIT_TOKEN bash "$AUDIT" 2>&1)" || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"CF_AUDIT_TOKEN is required"* ]]; then ok "live path: no CF_AUDIT_TOKEN exits exactly 2"; else bad "live path without a token: rc=$rc out=$out"; fi
mv "$FX/tokens.2.json" "$FX/tokens.2.held"
rc=0; out="$(live)" || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"no fixture"*"tokens.2.json"* ]]; then ok "live path: missing page 2 exits 2"; else bad "live path missing page 2 exited $rc: $out"; fi
mv "$FX/tokens.2.held" "$FX/tokens.2.json"

# tokens/permission_groups must be the whole listing in one answer (R6), else a partial report.
one_bad() {  # one_bad <name> <body> <want-substring>
  printf '%s\n' "$2" >"$FX/tokens_permission_groups.json"
  local rc=0 out
  out="$(live)" || rc=$?
  if [[ "$rc" -eq 2 && "$out" == *"$3"* && "$out" == *"$PARTIAL_T"* && "$out" == *"no holder verdict rendered"* && "$out" != *"scanned "* ]]; then
    ok "live path: tokens/permission_groups $1 exits 2"
  else bad "live path tokens/permission_groups $1: rc=$rc out=$out"; fi
}
ri() { jq -nc --argjson r "$LIVE_TPG" --argjson ri "$1" '{success:true, errors:[], result:$r, result_info:$ri}'; }
one_bad "success:false" '{"success":false,"errors":[],"result":[]}' "GET tokens/permission_groups: unexpected response"
one_bad "not JSON" 'not json' "GET tokens/permission_groups: unexpected response"
one_bad "total_pages 2" "$(ri '{"total_pages":2}')" "is not the whole listing"
one_bad "page 2" "$(ri '{"page":2}')" "is not the whole listing"
one_bad "total_count unequal to its length" "$(ri '{"total_count":61}')" "is not the whole listing"
one_bad "count unequal to its length" "$(ri '{"count":59}')" "is not the whole listing"
one_bad "empty" '{"success":true,"errors":[],"result":[]}' "listing tokens/permission_groups is empty"
printf '%s\n' "$(ri '{"page":1,"total_pages":1,"count":60,"total_count":60}')" >"$FX/tokens_permission_groups.json"
rc=0; out="$(live)" || rc=$?
if [[ "$rc" -eq 1 && "$out" == *"FLAG token \"late1\""* ]]; then ok "live path: a whole-listing result_info passes"; else bad "live path whole-listing result_info: rc=$rc out=$out"; fi
live_names
# A full iam/permission_groups page without total_pages is unreadable and prints the shape seen.
jq -nc --argjson r "$(jq -c '.[:50]' <<<"$LIVE_IPG")" '{success:true, result:$r}' >"$FX/iam_permission_groups.1.json"
rc=0; out="$(live)" || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"GET iam/permission_groups: unreadable result_info.total_pages"*"seen:"* && "$out" == *"$PARTIAL_I"* ]]; then
  ok "live path: a full iam/permission_groups page without total_pages exits 2 printing what it saw"
else bad "live path iam full page: rc=$rc out=$out"; fi
live_names
# A refused name listing (the deploy token without the read group): a partial report that still
# names the other listing's unknowns, the endpoint, 9109 and the read-scope remedy; with every
# other name classified it still exits 2. The token never reaches the output.
REMEDY="(error 9109, or HTTP 403) means the deploy token lacks the read group that listing needs (Account API Tokens Read for tokens/permission_groups, Account Settings Read for iam/permission_groups); re-minting the same shape gives the same refusal: the fix is a keyward-mint.js deploy-group change in its own PR (README, Custody names, Recovery cycle)."
refused() {  # refused <refused-stem> <partial-line> <other-stem-fixture> <other-body> <name>
  live_names
  touch "$FX/$1.refuse"
  printf '%s\n' "$4" >"$FX/$3"
  local rc=0 out
  out="$(live)" || rc=$?
  if [[ "$rc" -eq 2 && "$out" == *"$2"* && "$out" == *"9109"* && "$out" == *"$REMEDY"* \
    && "$out" == *"unclassified permission_groups name $UQ"* && "$out" != *"tok-secret"* && "$out" != *"scanned "* ]]; then
    ok "live path: $5 refused, the other listing's unknown still named"
  else bad "live path $5 refused with an unknown: rc=$rc out=$out"; fi
  live_names
  touch "$FX/$1.refuse"
  rc=0; out="$(live)" || rc=$?
  if [[ "$rc" -eq 2 && "$out" == *"$2"* && "$out" == *"9109"* && "$out" == *"no holder verdict rendered"* \
    && "$out" != *"unclassified"* && "$out" != *"tok-secret"* && "$out" != *"scanned "* ]]; then
    ok "live path: $5 refused with every other name classified still exits 2"
  else bad "live path $5 refused: rc=$rc out=$out"; fi
}
refused tokens_permission_groups "$PARTIAL_T" iam_permission_groups.1.json \
  "$(page "$(jq -c --arg u "$U" '. + [{id: "igU", name: $u}]' <<<"$LIVE_IPG")" 1 1 61)" tokens/permission_groups
refused iam_permission_groups "$PARTIAL_I" tokens_permission_groups.json \
  "$(jq -nc --argjson r "$LIVE_TPG" --arg u "$U" '{success:true, errors:[], result:($r + [{id: "tgU", name: $u}])}')" iam/permission_groups
live_names

# A 200 from curl is not an answer: success:false, or a page count the loop
# cannot trust, exits 2.
cp "$FX/tokens.1.json" "$FX/tokens.1.held"
live_bad() {  # live_bad <name> <page-1 body> <want-substring>
  printf '%s\n' "$2" >"$FX/tokens.1.json"
  local rc=0 out
  out="$(live)" || rc=$?
  if [[ "$rc" -eq 2 && "$out" == *"$3"* ]]; then ok "live path: $1 exits 2"; else bad "live path $1: rc=$rc out=$out"; fi
}
live_bad "curl 0 with success:false" '{"success":false,"errors":[{"code":9109,"message":"x"}],"result":null}' "unexpected response"
live_bad "curl 0 with success:false and a result" "{\"success\":false,\"errors\":[],\"result\":[$DEPLOY]}" "unexpected response"
for tp in 0 1001 1.5 '"2"' -1; do
  live_bad "total_pages=$tp" "$(jq -nc --argjson r "[$DEPLOY,$WATCH]" --argjson n "$tp" '{success:true, result:$r, result_info:{page:1, total_pages:$n}}')" "total_pages"
done
FULL="$(jq -nc --argjson t "$DEPLOY" '[range(50) as $i | $t | .id = (if $i == 0 then "deploy1" else "w\($i)" end) | .policies[0].permission_groups = [{id:"g", name:(if $i == 0 then "Workers Scripts Write" else "Workers Scripts Read" end)}]]')"
live_bad "a full page without total_pages" "$(jq -nc --argjson r "$FULL" '{success:true, result:$r}')" "total_pages"
printf '%s\n' "$(jq -nc --argjson r "[$DEPLOY]" '{success:true, result:$r}')" >"$FX/tokens.1.json"
rc=0; out="$(live)" || rc=$?
if [[ "$rc" -eq 0 && "$out" == *"flags=0"* ]]; then ok "live path: a short page without total_pages is one page"; else bad "live path short page: rc=$rc out=$out"; fi
# An empty collection comes back as total_pages 0 and total_count 0 (measured
# on the live iam/user_groups listing of an account with no user groups): one
# empty page, not an unreadable count. total_pages 0 beside a non-empty result
# still exits 2 (the loop above).
page "[]" 1 0 0 >"$FX/iam_user_groups.1.json"
rc=0; out="$(live)" || rc=$?
if [[ "$rc" -eq 0 && "$out" == *"flags=0"* && "$(grep -c 'user_groups?per_page=50&page=' "$FX/log")" -eq 1 ]]; then
  ok "live path: an empty listing with total_pages 0 and total_count 0 is one empty page"
else bad "live path empty listing: rc=$rc out=$out"; fi
# The 0 is read as empty only beside a total_count of exactly 0: an absent or
# non-zero count (a filtered answer) and a negative page count stay unreadable.
groups_bad() {  # groups_bad <name> <page-1 body>
  printf '%s\n' "$2" >"$FX/iam_user_groups.1.json"
  local rc=0 out
  out="$(live)" || rc=$?
  if [[ "$rc" -eq 2 && "$out" == *"user_groups: unreadable result_info.total_pages"* ]]; then ok "live path: $1 exits 2"; else bad "live path $1: rc=$rc out=$out"; fi
}
groups_bad "an empty listing with total_pages 0 and no total_count" "$(page "[]" 1 0)"
groups_bad "an empty listing with total_pages 0 and total_count 7" "$(page "[]" 1 0 7)"
groups_bad "an empty listing with total_pages -1" "$(page "[]" 1 -1 0)"
groups_bad "total_pages 0 and total_count 0 beside a holder" "$(page "[$(ugroup ug9 allow 'Workers Scripts Read')]" 1 0 0)"
page "[]" 1 1 >"$FX/iam_user_groups.1.json"
mv "$FX/tokens.1.held" "$FX/tokens.1.json"
# Page 2 and later must repeat page 1's count. An empty page 2 saying 0 is not
# the empty-collection case, and a page 2 that shrinks the count would end the
# walk before page 3, where a holder may have moved.
cp "$FX/tokens.2.json" "$FX/tokens.2.held"
page "[]" 2 0 0 >"$FX/tokens.2.json"
rc=0; out="$(live)" || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"GET tokens: unreadable result_info.total_pages"* ]]; then ok "live path: page 2 saying total_pages 0 exits 2"; else bad "live path page 2 total_pages 0: rc=$rc out=$out"; fi
page "[$DEPLOY,$WATCH]" 1 3 >"$FX/tokens.1.json"
page "[$(tok late1 active 'Workers Scripts Write')]" 2 2 >"$FX/tokens.2.json"
rc=0; out="$(live)" || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"total_pages changed from 3 to 2 on page 2"* && "$(grep -c 'tokens?per_page=50&page=3$' "$FX/log")" -eq 0 ]]; then
  ok "live path: a page 2 that shrinks the page count exits 2"
else bad "live path shrinking count: rc=$rc out=$out"; fi
# total_count pins the walk too. An insert or delete that keeps the page count
# moves the count; a short page or a holder repeated across a boundary leaves
# the rows read short of, or duplicated against, the stated count.
tc_bad() {  # tc_bad <name> <page-1> <page-2> <want>
  printf '%s\n' "$2" >"$FX/tokens.1.json"; printf '%s\n' "$3" >"$FX/tokens.2.json"
  local rc=0 out
  out="$(live)" || rc=$?
  if [[ "$rc" -eq 2 && "$out" == *"$4"* ]]; then ok "live path: $1 exits 2"; else bad "live path $1: rc=$rc out=$out"; fi
}
LATE="$(tok late1 active 'Workers Scripts Write')"
tc_bad "total_count changing between pages" "$(page "[$DEPLOY,$WATCH]" 1 2 3)" "$(page "[$LATE]" 2 2 4)" "total_count changed from 3 to 4 on page 2"
tc_bad "fewer rows than total_count" "$(page "[$DEPLOY,$WATCH]" 1 2 4)" "$(page "[$LATE]" 2 2 4)" '"rows":3,"distinct_ids":3} against total_count 4'
tc_bad "a holder repeated across pages" "$(page "[$DEPLOY,$WATCH]" 1 2 3)" "$(page "[$WATCH]" 2 2 3)" '"rows":3,"distinct_ids":2} against total_count 3'
page "[$DEPLOY,$WATCH]" 1 2 3 >"$FX/tokens.1.json"; page "[$LATE]" 2 2 3 >"$FX/tokens.2.json"
rc=0; out="$(live)" || rc=$?
if [[ "$rc" -eq 1 && "$out" == *"FLAG token \"late1\""* ]]; then ok "live path: a walk matching total_count reads every page"; else bad "live path matching total_count: rc=$rc out=$out"; fi
page "[$DEPLOY,$WATCH]" 1 2 >"$FX/tokens.1.json"
mv "$FX/tokens.2.held" "$FX/tokens.2.json"

# --- the classification file is checked before any request (Guard 2) ----------------
# live_copy <names-file|absent>: runs a copy of the audit in live mode with the given file beside
# it as keyward-custody-names.json (or none), the fake curl on PATH. In fixture mode curl is never
# called, so an empty log there proves nothing; and the production path is beside the script, so
# "file absent" needs a copy. LC_NO_ACCT=1 leaves CF_ACCOUNT_ID unset. Sets rc and out.
lc_n=0
live_copy() {
  lc_n=$((lc_n + 1))
  local d="$T/lc.$lc_n" acct=("CF_ACCOUNT_ID=$ACCT")
  mkdir -p "$d"
  cp "$AUDIT" "$d/keyward-custody-audit.sh"
  if [[ "$1" != absent ]]; then cp "$1" "$d/keyward-custody-names.json"; fi
  if [[ -n "${LC_NO_ACCT:-}" ]]; then acct=(); fi
  : >"$FX/log"
  rc=0; out="$(env -u CF_ACCOUNT_ID "${acct[@]}" PATH="$FX/bin:$PATH" FAKE_CURL_DIR="$FX" FAKE_CURL_LOG="$FX/log" FAKE_CURL_ACCT=$ACCT \
    FAKE_CURL_TOKEN=tok-secret CF_AUDIT_TOKEN=tok-secret KEYWARD_ALLOW_TOKEN_IDS=deploy1 KEYWARD_CUSTODIANS_FILE="$FX/custodians" \
    bash ${LC_TRACE:+-x} "$d/keyward-custody-audit.sh" 2>&1)" || rc=$?
}
g2() {  # g2 <label> <file-content> <want-substring>
  printf '%s' "$2" >"$T/g2.json"
  live_copy "$T/g2.json"
  if [[ "$rc" -eq 2 && ! -s "$FX/log" && "$out" == *"keyward-custody-names.json"* && "$out" == *"$3"* ]]; then
    ok "names file $1 exits 2 before any request"
  else bad "names file $1: rc=$rc log=$(cat "$FX/log") out=$out"; fi
}
GOOD_PG='"permission_groups":{"custody":["A Write"],"safe":["A Read"]}'
g2 "invalid JSON" '{"source":' "not exactly one JSON value"
g2 "two JSON values" "{\"source\":\"x\",$GOOD_PG,\"roles\":{\"custody\":[],\"safe\":[]}}{}" "not exactly one JSON value"
g2 "without roles" "{\"source\":\"x\",$GOOD_PG}" "roles is not an object"
g2 "with a class that is not an array" "{\"source\":\"x\",\"permission_groups\":{\"custody\":\"A Write\",\"safe\":[]},\"roles\":{\"custody\":[],\"safe\":[]}}" "permission_groups.custody is not an array"
g2 "with a number element" "{\"source\":\"x\",$GOOD_PG,\"roles\":{\"custody\":[5],\"safe\":[]}}" "roles.custody holds an element that is not a non-empty string"
g2 "with an empty-string element" "{\"source\":\"x\",$GOOD_PG,\"roles\":{\"custody\":[],\"safe\":[\"\"]}}" "roles.safe holds an element that is not a non-empty string"
g2 "with an overlap in permission_groups" '{"source":"x","permission_groups":{"custody":["A Write"],"safe":["A Write"]},"roles":{"custody":[],"safe":[]}}' 'permission_groups: ["A Write"] in both custody and safe'
g2 "with an overlap in roles after a compliant first namespace" "{\"source\":\"x\",$GOOD_PG,\"roles\":{\"custody\":[\"R\"],\"safe\":[\"R\"]}}" 'roles: ["R"] in both custody and safe'
live_copy absent
if [[ "$rc" -eq 2 && ! -s "$FX/log" && "$out" == *"keyward-custody-names.json is missing"* ]]; then ok "names file absent in live mode exits 2 naming the path"; else bad "names file absent: rc=$rc out=$out"; fi
LC_NO_ACCT=1 live_copy "$NAMES"
if [[ "$rc" -eq 2 && ! -s "$FX/log" && "$out" == *"CF_ACCOUNT_ID is required"* ]]; then ok "unset CF_ACCOUNT_ID exits exactly 2 before any request"; else bad "unset CF_ACCOUNT_ID: rc=$rc out=$out"; fi
printf '{' >"$T/g2.json"
LC_TRACE=1 live_copy "$T/g2.json"
if [[ "$rc" -eq 78 && ! -s "$FX/log" && "$out" != *"tok-secret"* ]]; then ok "xtrace with a token refuses (78) before reading a malformed names file"; else bad "xtrace before the names file: rc=$rc"; fi
live_copy "$NAMES"
if [[ "$rc" -eq 1 && "$out" == *"FLAG token \"late1\""* ]]; then ok "live_copy control: a copy with the committed file audits"; else bad "live_copy control: rc=$rc out=$out"; fi

# --- xtrace refusal (#7797): a traced run with a live token exits 78 and never
# reaches curl, so the bearer cannot land in the trace.
: >"$FX/log"
rc=0; out="$(PATH="$FX/bin:$PATH" FAKE_CURL_DIR="$FX" FAKE_CURL_LOG="$FX/log" FAKE_CURL_ACCT=$ACCT FAKE_CURL_TOKEN=tok-secret \
  CF_ACCOUNT_ID=$ACCT CF_AUDIT_TOKEN=tok-secret KEYWARD_ALLOW_TOKEN_IDS=deploy1 KEYWARD_CUSTODIANS_FILE="$FX/custodians" \
  bash -x "$AUDIT" 2>&1)" || rc=$?
if [[ "$rc" -eq 78 && "$out" == *"refusing to trace"* && "$out" != *"tok-secret"* && ! -s "$FX/log" ]]; then
  ok "xtrace with a live token is refused before any request"
else bad "xtrace refusal: rc=$rc"; fi
# The refusal runs before the EXIT trap exists, so its own failed write (stderr closed) must still
# exit 78, never errexit's 1 ("flagged holders").
: >"$FX/log"
rc=0; PATH="$FX/bin:$PATH" FAKE_CURL_DIR="$FX" FAKE_CURL_LOG="$FX/log" FAKE_CURL_ACCT=$ACCT FAKE_CURL_TOKEN=tok-secret \
  CF_ACCOUNT_ID=$ACCT CF_AUDIT_TOKEN=tok-secret KEYWARD_ALLOW_TOKEN_IDS=deploy1 KEYWARD_CUSTODIANS_FILE="$FX/custodians" \
  bash -x "$AUDIT" >/dev/null 2>&- || rc=$?
if [[ "$rc" -eq 78 && ! -s "$FX/log" ]]; then ok "xtrace refusal with stderr closed still exits 78"; else bad "xtrace refusal, stderr closed: rc=$rc"; fi
# The refusal keys on the token: a traced fixture run without one still audits.
rc=0; out="$(env -u CF_AUDIT_TOKEN CF_ACCOUNT_ID=$ACCT KEYWARD_ALLOW_TOKEN_IDS=deploy1 KEYWARD_CUSTODIANS_FILE="$T/clean/custodians" \
  KEYWARD_AUDIT_FIXTURE_DIR="$T/clean" bash -x "$AUDIT" 2>&1)" || rc=$?
if [[ "$rc" -eq 0 && "$out" != *"refusing to trace"* && "$out" == *"flags=0"* ]]; then
  ok "xtrace without a token runs the audit"
else bad "xtrace without a token: rc=$rc"; fi

# A failed write of the report (stdout closed) is could-not-measure (2), never errexit's 1.
rc=0; env -u CF_AUDIT_TOKEN CF_ACCOUNT_ID=$ACCT KEYWARD_ALLOW_TOKEN_IDS=deploy1 KEYWARD_CUSTODIANS_FILE="$T/clean/custodians" \
  KEYWARD_AUDIT_FIXTURE_DIR="$T/clean" bash "$AUDIT" >&- 2>"$T/closed.err" || rc=$?
if [[ "$rc" -eq 2 && "$(cat "$T/closed.err")" == *"could not write the report"* ]]; then ok "a failed write of the report exits 2"; else bad "closed stdout: rc=$rc err=$(cat "$T/closed.err")"; fi

# A failed write of the unclassified report (stderr full) is 2 as well: die's own write may fail too.
rc=0; env -u CF_AUDIT_TOKEN CF_ACCOUNT_ID=$ACCT KEYWARD_ALLOW_TOKEN_IDS=deploy1 KEYWARD_CUSTODIANS_FILE="$T/unknown-held-token/custodians" \
  KEYWARD_AUDIT_FIXTURE_DIR="$T/unknown-held-token" bash "$AUDIT" >/dev/null 2>/dev/full || rc=$?
if [[ "$rc" -eq 2 ]]; then ok "an unknown name with stderr full exits 2"; else bad "stderr full beside an unknown: rc=$rc"; fi
# A shell-level abort (here a readonly variable planted through BASH_ENV; an unbound variable
# aborts the same way) exits 2 through the EXIT trap, never 1 ("flagged").
printf 'readonly failed=planted\n' >"$T/abort.env"
rc=0; out="$(env -u CF_AUDIT_TOKEN BASH_ENV="$T/abort.env" CF_ACCOUNT_ID=$ACCT KEYWARD_ALLOW_TOKEN_IDS=deploy1 KEYWARD_CUSTODIANS_FILE="$T/clean/custodians" \
  KEYWARD_AUDIT_FIXTURE_DIR="$T/clean" bash "$AUDIT" 2>&1)" || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"failed: readonly variable"* && "$out" != *"scanned "* ]]; then ok "a shell-level abort exits 2, not 1"; else bad "shell-level abort: rc=$rc out=$out"; fi

if [[ "$fail" -ne 0 ]]; then printf '%s passed, %s failed\n' "$pass" "$fail"; exit 1; fi
# The bound sits directly above a multi-line `if`: scripts/guard-vacuity-floor.test.sh slices back
# through adjacent assignments only and forward to a `fi` on its own line.
EXPECTED=239
if [[ "$pass" -lt "$EXPECTED" ]]; then
  printf 'anti-vacuity: %s < %s\n' "$pass" "$EXPECTED" >&2
  exit 1
fi
printf '%s passed, 0 failed\n' "$pass"
