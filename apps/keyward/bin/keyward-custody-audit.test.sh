#!/usr/bin/env bash
# Tests for keyward-custody-audit.sh against synthesized API fixtures, plus one
# live-path run through a fake `curl` on PATH (pagination and argv shape).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AUDIT="$HERE/keyward-custody-audit.sh"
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
    '{id:$id, status:"accepted", user:{email:$em}, roles:[{name:"Analytics"}],
      policies:[{access:$acc, permission_groups:[{id:"pg", name:$pg}], resource_groups:[]}]}'
}
# ugroup <id> <access> <permission-group-name>
ugroup() {
  jq -nc --arg id "$1" --arg acc "$2" --arg pg "$3" \
    '{id:$id, name:("group-"+$id), status:"V", policies:[{access:$acc, permission_groups:[{id:"pg", name:$pg}]}]}'
}

# case_ <name> <want-rc> <want-substring> <tokens-json-array> <members-json-array> [custodians]
# Env per call: UGROUPS (user groups array, default []), ALLOW (default "deploy1").
case_() {
  local name="$1" want="$2" sub="$3" toks="$4" mems="$5" cust="${6:-}" d="$T/$1"
  mkdir -p "$d"
  printf '{"result":%s}' "$toks" >"$d/tokens.json"
  printf '{"result":%s}' "$mems" >"$d/members.json"
  printf '{"result":%s}' "${UGROUPS:-[]}" >"$d/user_groups.json"
  printf '%s\n' "$cust" >"$d/custodians"
  local out rc=0
  out="$(CF_ACCOUNT_ID=$ACCT KEYWARD_ALLOW_TOKEN_IDS="${ALLOW:-deploy1}" KEYWARD_CUSTODIANS_FILE="$d/custodians" \
    KEYWARD_AUDIT_FIXTURE_DIR="$d" bash "$AUDIT" 2>&1)" || rc=$?
  if [[ "$rc" -eq "$want" && "$out" == *"$sub"* ]]; then ok "$name (rc=$rc)"; else bad "$name: rc=$rc want=$want out=$out"; fi
}

OWNER="$(mem m-owner op@example.test 'Super Administrator - All Privileges')"
READER="$(mem m-ro ro@example.test 'Analytics')"
DEPLOY="$(tok deploy1 active 'Workers Scripts Write' 'Workers Routes Write')"
WATCH="$(tok watch1 active 'Workers Scripts Read')"

case_ clean 0 "flags=0" "[$DEPLOY,$WATCH]" "[$OWNER,$READER]" "m-owner"
case_ custodian-by-email 0 "named custodian" "[$DEPLOY]" "[$OWNER]" "OP@example.test"
case_ ci-token-workers-edit 1 "FLAG token ci1" "[$DEPLOY,$(tok ci1 active 'Workers Scripts Write')]" "[$OWNER]" "m-owner"
case_ token-minter 1 "Account API Tokens Write" "[$DEPLOY,$(tok mint9 active 'Account API Tokens Write')]" "[$OWNER]" "m-owner"
case_ pages-edit 1 "Pages Write" "[$DEPLOY,$(tok pg1 active 'Pages Write')]" "[$OWNER]" "m-owner"
case_ dns-edit 1 "DNS Write" "[$DEPLOY,$(tok dns1 active 'DNS Write')]" "[$OWNER]" "m-owner"
# Workers permission groups named "<Thing> Admin|Editor" rather than "Write"
# (measured in the live permission_groups listing): each edits Worker scripts.
for g in 'Workers Editor' 'Workers Admin' 'Individual Workers Admin' 'Individual Workers Editor' \
  'Workers Namespace Admin' 'Workers Namespace Editor' 'Workers CI Write'; do
  case_ "token-${g// /-}" 1 "FLAG token x1 (tok-x1): $g" "[$DEPLOY,$(tok x1 active "$g")]" "[$OWNER]" "m-owner"
done
for r in 'Developer Platform Admin' 'Developer Platform Editor' 'Workers Editor'; do
  case_ "member-role-${r// /-}" 1 "FLAG member m-3" "[$DEPLOY]" "[$OWNER,$(mem m-3 three@example.test "$r")]" "m-owner"
done
case_ workers-read-groups-not-flagged 0 "flags=0" "[$DEPLOY,$(tok r1 active 'Workers Scripts Read' 'Workers Routes Read' 'Workers CI Read')]" "[$OWNER,$(mem m-4 four@example.test 'Developer Platform Content Read-Only')]" "m-owner"
case_ disabled-token-ignored 0 "flags=0" "[$DEPLOY,$(tok old1 disabled 'Workers Scripts Write')]" "[$OWNER]" "m-owner"
ALLOW="deploy1 minter1" case_ allowed-minter 0 "allowed holder" "[$DEPLOY,$(tok minter1 active 'Account API Tokens Write')]" "[$OWNER]" "m-owner"
case_ uncustodied-admin 1 "FLAG member m-owner" "[$DEPLOY]" "[$OWNER]" ""
case_ second-admin 1 "FLAG member m-2" "[$DEPLOY]" "[$OWNER,$(mem m-2 two@example.test 'Administrator')]" "m-owner"
case_ empty-members-is-blind 2 "members list is empty" "[$DEPLOY]" "[]" "m-owner"
case_ readonly-member 0 "flags=0" "[$DEPLOY]" "[$OWNER,$READER]" "m-owner"

# --- names must parse, or the audit cannot measure (exit 2, never 0) ---------------
NAMELESS_PG='{"id":"odd1","name":"odd","status":"active","policies":[{"effect":"allow","permission_groups":[{"id":"g"}]}]}'
case_ nameless-permission-group-blind 2 "without a name" "[$DEPLOY,$NAMELESS_PG,$(tok ci9 active 'Workers Scripts Write')]" "[$OWNER]" "m-owner"
case_ nameless-role-blind 2 "without a name" "[$DEPLOY]" "[$OWNER,{\"id\":\"m-n\",\"status\":\"accepted\",\"user\":{\"email\":\"n@example.test\"},\"roles\":[{\"id\":\"r\"}]}]" "m-owner"
NAMELESS_TOK='{"id":"ci9","status":"active","policies":[{"effect":"allow","permission_groups":[{"id":"g","name":"Workers Scripts Write"}]}]}'
case_ nameless-token-flagged 1 "FLAG token ci9" "[$DEPLOY,$NAMELESS_TOK]" "[$OWNER]" "m-owner"
TAB_TOK='{"id":"ci8","name":"a\tb","status":"active","policies":[{"effect":"allow","permission_groups":[{"id":"g","name":"Workers Scripts Write"}]}]}'
case_ tab-in-token-name-flagged 1 "FLAG token ci8" "[$DEPLOY,$TAB_TOK]" "[$OWNER]" "m-owner"

# --- the allowed token ids prove the names were parsed -------------------------------
ALLOW="deploy1 ghost1" case_ allowed-token-absent-blind 2 "ghost1" "[$DEPLOY]" "[$OWNER]" "m-owner"
ALLOW="deploy1 watch1" case_ allowed-token-without-custody-blind 2 "watch1" "[$DEPLOY,$WATCH]" "[$OWNER]" "m-owner"

# --- statuses: only explicit inactive states are skipped -----------------------------
case_ empty-status-token-flagged 1 "FLAG token ci7" "[$DEPLOY,$(tok ci7 - 'Workers Scripts Write')]" "[$OWNER]" "m-owner"
case_ empty-status-member-flagged 1 "FLAG member m-3" "[$DEPLOY]" "[$OWNER,$(mem m-3 three@example.test 'Administrator' -)]" "m-owner"
case_ pending-admin-flagged 1 "FLAG member m-4" "[$DEPLOY]" "[$OWNER,$(mem m-4 four@example.test 'Administrator' pending)]" "m-owner"
case_ rejected-admin-skipped 0 "flags=0" "[$DEPLOY]" "[$OWNER,$(mem m-5 five@example.test 'Administrator' rejected)]" "m-owner"

# --- custodian matching ---------------------------------------------------------------
case_ empty-email-empty-custodians-flagged 1 "FLAG member m-6" "[$DEPLOY]" "[$(mem m-6 '' 'Administrator')]" $'\n   \n'
case_ empty-email-with-custodians-flagged 1 "FLAG member m-6" "[$DEPLOY]" "[$OWNER,$(mem m-6 '' 'Administrator')]" $'m-owner\n\n'

# --- case-insensitive names ------------------------------------------------------------
case_ case-variant-role-flagged 1 "FLAG member m-7" "[$DEPLOY]" "[$OWNER,$(mem m-7 seven@example.test 'Super Administrator - all privileges')]" "m-owner"
case_ case-variant-group-flagged 1 "FLAG token ci6" "[$DEPLOY,$(tok ci6 active 'workers scripts write')]" "[$OWNER]" "m-owner"

# --- member policies (current RBAC) ----------------------------------------------------
case_ policy-member-administrator 1 "FLAG member m-8" "[$DEPLOY]" "[$OWNER,$(pmem m-8 eight@example.test allow 'Administrator')]" "m-owner"
case_ policy-member-domain-admin 1 "FLAG member m-9" "[$DEPLOY]" "[$OWNER,$(pmem m-9 nine@example.test allow 'Domain Administrator')]" "m-owner"
case_ policy-member-workers-write 1 "FLAG member m-10" "[$DEPLOY]" "[$OWNER,$(pmem m-10 ten@example.test allow 'Workers Scripts Write')]" "m-owner"
case_ policy-member-deny-not-flagged 0 "flags=0" "[$DEPLOY]" "[$OWNER,$(pmem m-11 eleven@example.test deny 'Administrator')]" "m-owner"
DENY_TOK="$(jq -nc '{id:"ci5", name:"deny", status:"active", policies:[{effect:"deny", permission_groups:[{id:"g", name:"Workers Scripts Write"}]}]}')"
case_ deny-effect-token-not-flagged 0 "flags=0" "[$DEPLOY,$DENY_TOK]" "[$OWNER]" "m-owner"

# --- account user groups ---------------------------------------------------------------
UGROUPS="[$(ugroup ug1 allow 'Administrator')]" case_ user-group-admin-flagged 1 "FLAG group ug1" "[$DEPLOY]" "[$OWNER]" "m-owner"
UGROUPS="[$(ugroup ug2 allow 'Workers Scripts Write')]" case_ user-group-workers-flagged 1 "FLAG group ug2" "[$DEPLOY]" "[$OWNER]" "m-owner"
UGROUPS="[$(ugroup ug7 allow 'Workers Namespace Editor')]" case_ user-group-workers-namespace-flagged 1 "FLAG group ug7 (group-ug7): Workers Namespace Editor" "[$DEPLOY]" "[$OWNER]" "m-owner"
UGROUPS="[$(ugroup ug3 deny 'Administrator'),$(ugroup ug4 allow 'Analytics')]" case_ user-group-harmless 0 "flags=0" "[$DEPLOY]" "[$OWNER]" "m-owner"
UGROUPS='[{"id":"ug5","name":"g","policies":[{"access":"allow","permission_groups":[{"id":"pg"}]}]}]' \
  case_ user-group-nameless-permission-group-blind 2 "without a name" "[$DEPLOY]" "[$OWNER]" "m-owner"

# --- a missing list is could-not-measure (exit 2), never "no grants" ----------------
case_ token-without-policies-blind 2 "token ci4 has no policies array" "[$DEPLOY,{\"id\":\"ci4\",\"name\":\"x\",\"status\":\"active\"}]" "[$OWNER]" "m-owner"
case_ token-policies-not-array-blind 2 "has no policies array" "[$DEPLOY,{\"id\":\"ci3\",\"status\":\"active\",\"policies\":{}}]" "[$OWNER]" "m-owner"
case_ policy-without-permission-groups-blind 2 "has no permission_groups array" "[$DEPLOY,{\"id\":\"ci2\",\"status\":\"active\",\"policies\":[{\"effect\":\"allow\"}]}]" "[$OWNER]" "m-owner"
case_ member-without-roles-or-policies-blind 2 "member m-12 has neither roles nor policies" "[$DEPLOY]" "[$OWNER,{\"id\":\"m-12\",\"status\":\"accepted\",\"user\":{\"email\":\"t@example.test\"}}]" "m-owner"
case_ member-null-roles-blind 2 "member m-13 has no roles array" "[$DEPLOY]" "[$OWNER,{\"id\":\"m-13\",\"status\":\"accepted\",\"roles\":null}]" "m-owner"
case_ member-null-policies-blind 2 "member m-14 has no policies array" "[$DEPLOY]" "[$OWNER,{\"id\":\"m-14\",\"status\":\"accepted\",\"roles\":[],\"policies\":null}]" "m-owner"
case_ member-policies-only-harmless 0 "flags=0" "[$DEPLOY]" "[$OWNER,{\"id\":\"m-15\",\"status\":\"accepted\",\"policies\":[{\"access\":\"allow\",\"permission_groups\":[{\"id\":\"pg\",\"name\":\"Analytics\"}]}]}]" "m-owner"
case_ member-policies-only-flagged 1 "FLAG member m-16" "[$DEPLOY]" "[$OWNER,{\"id\":\"m-16\",\"status\":\"accepted\",\"policies\":[{\"access\":\"allow\",\"permission_groups\":[{\"id\":\"pg\",\"name\":\"Administrator\"}]}]}]" "m-owner"
UGROUPS='[{"id":"ug6","name":"g"}]' case_ user-group-without-policies-blind 2 "user group ug6 has no policies array" "[$DEPLOY]" "[$OWNER]" "m-owner"

# Could-not-measure: a fixture without .result must exit 2, never 0.
mkdir -p "$T/broken" && echo '{}' >"$T/broken/tokens.json" && echo '{"result":[]}' >"$T/broken/members.json" && echo '{"result":[]}' >"$T/broken/user_groups.json"
rc=0; CF_ACCOUNT_ID=$ACCT KEYWARD_AUDIT_FIXTURE_DIR="$T/broken" bash "$AUDIT" >/dev/null 2>&1 || rc=$?
if [[ "$rc" -eq 2 ]]; then ok "missing .result exits 2"; else bad "missing .result exited $rc"; fi
# A missing user-groups listing is could-not-measure, never skipped.
mkdir -p "$T/nogroups"
printf '{"result":[%s]}' "$DEPLOY" >"$T/nogroups/tokens.json"
printf '{"result":[%s]}' "$OWNER" >"$T/nogroups/members.json"
printf 'm-owner\n' >"$T/nogroups/custodians"
rc=0; CF_ACCOUNT_ID=$ACCT KEYWARD_ALLOW_TOKEN_IDS=deploy1 KEYWARD_CUSTODIANS_FILE="$T/nogroups/custodians" KEYWARD_AUDIT_FIXTURE_DIR="$T/nogroups" bash "$AUDIT" >/dev/null 2>&1 || rc=$?
if [[ "$rc" -eq 2 ]]; then ok "missing user_groups exits 2"; else bad "missing user_groups exited $rc"; fi

# --- live path: a fake curl that serves a 2-page token listing ------------------------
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
re="^https://api\.cloudflare\.com/client/v4/accounts/${FAKE_CURL_ACCT}/(tokens|members|iam/user_groups)\?per_page=50&page=([0-9]+)$"
[[ ${12} =~ $re ]] || { echo "fake curl: unexpected url ${12}" >&2; exit 97; }
f="$FAKE_CURL_DIR/${BASH_REMATCH[1]//\//_}.${BASH_REMATCH[2]}.json"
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
live() {
  : >"$FX/log"
  PATH="$FX/bin:$PATH" FAKE_CURL_DIR="$FX" FAKE_CURL_LOG="$FX/log" FAKE_CURL_ACCT=$ACCT FAKE_CURL_TOKEN=tok-secret \
    CF_ACCOUNT_ID=$ACCT CF_AUDIT_TOKEN="${1:-tok-secret}" KEYWARD_ALLOW_TOKEN_IDS=deploy1 KEYWARD_CUSTODIANS_FILE="$FX/custodians" \
    bash "$AUDIT" 2>&1
}
rc=0; out="$(live)" || rc=$?
if [[ "$rc" -eq 1 && "$out" == *"FLAG token late1"* && "$(grep -c 'tokens?per_page=50&page=2$' "$FX/log")" -eq 1 ]]; then
  ok "live path reads page 2 of tokens (rc=$rc)"
else
  bad "live path page 2: rc=$rc out=$out log=$(cat "$FX/log")"
fi
rc=0; out="$(live wrong-token)" || rc=$?
# The fake's own refusal names the check that fired: only the auth header may.
if [[ "$rc" -eq 2 && "$out" == *"fake curl: bad auth header"* && "$out" != *"unexpected args"* && "$out" != *"unexpected url"* ]]; then
  ok "live path: a wrong token is refused by the auth check and exits 2"
else bad "live path wrong token: rc=$rc out=$out"; fi
mv "$FX/tokens.2.json" "$FX/tokens.2.held"
rc=0; out="$(live)" || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"no fixture"*"tokens.2.json"* ]]; then ok "live path: missing page 2 exits 2"; else bad "live path missing page 2 exited $rc: $out"; fi
mv "$FX/tokens.2.held" "$FX/tokens.2.json"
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
groups_bad "total_pages 0 and total_count 0 beside a holder" "$(page "[$(ugroup ug9 allow Analytics)]" 1 0 0)"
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
if [[ "$rc" -eq 1 && "$out" == *"FLAG token late1"* ]]; then ok "live path: a walk matching total_count reads every page"; else bad "live path matching total_count: rc=$rc out=$out"; fi
page "[$DEPLOY,$WATCH]" 1 2 >"$FX/tokens.1.json"
mv "$FX/tokens.2.held" "$FX/tokens.2.json"

# --- xtrace refusal (#7797): a traced run with a live token exits 78 and never
# reaches curl, so the bearer cannot land in the trace.
: >"$FX/log"
rc=0; out="$(PATH="$FX/bin:$PATH" FAKE_CURL_DIR="$FX" FAKE_CURL_LOG="$FX/log" FAKE_CURL_ACCT=$ACCT FAKE_CURL_TOKEN=tok-secret \
  CF_ACCOUNT_ID=$ACCT CF_AUDIT_TOKEN=tok-secret KEYWARD_ALLOW_TOKEN_IDS=deploy1 KEYWARD_CUSTODIANS_FILE="$FX/custodians" \
  bash -x "$AUDIT" 2>&1)" || rc=$?
if [[ "$rc" -eq 78 && "$out" == *"refusing to trace"* && "$out" != *"tok-secret"* && ! -s "$FX/log" ]]; then
  ok "xtrace with a live token is refused before any request"
else bad "xtrace refusal: rc=$rc"; fi
# The refusal keys on the token: a traced fixture run without one still audits.
rc=0; out="$(env -u CF_AUDIT_TOKEN CF_ACCOUNT_ID=$ACCT KEYWARD_ALLOW_TOKEN_IDS=deploy1 KEYWARD_CUSTODIANS_FILE="$T/clean/custodians" \
  KEYWARD_AUDIT_FIXTURE_DIR="$T/clean" bash -x "$AUDIT" 2>&1)" || rc=$?
if [[ "$rc" -eq 0 && "$out" != *"refusing to trace"* && "$out" == *"flags=0"* ]]; then
  ok "xtrace without a token runs the audit"
else bad "xtrace without a token: rc=$rc"; fi

if [[ "$fail" -ne 0 ]]; then printf '%s passed, %s failed\n' "$pass" "$fail"; exit 1; fi
# The bound sits directly above a multi-line `if`: scripts/guard-vacuity-floor.test.sh slices back
# through adjacent assignments only and forward to a `fi` on its own line.
EXPECTED=60
if [[ "$pass" -lt "$EXPECTED" ]]; then
  printf 'anti-vacuity: %s < %s\n' "$pass" "$EXPECTED" >&2
  exit 1
fi
printf '%s passed, 0 failed\n' "$pass"
