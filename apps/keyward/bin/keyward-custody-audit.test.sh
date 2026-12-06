#!/usr/bin/env bash
# Tests for keyward-custody-audit.sh against synthesized API fixtures.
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

# tok <id> <status> <group-name>...
tok() {
  local id="$1" st="$2"; shift 2
  jq -nc --arg id "$id" --arg st "$st" --args '{id:$id, name:("tok-"+$id), status:$st,
    policies:[{effect:"allow", permission_groups:[$ARGS.positional[] | {id:"g", name:.}]}]}' "$@"
}
mem() { jq -nc --arg id "$1" --arg em "$2" --arg role "$3" '{id:$id, status:"accepted", user:{email:$em}, roles:[{name:$role}]}'; }

# case <name> <want-rc> <want-substring> <tokens-json-array> <members-json-array> [custodians]
case_() {
  local name="$1" want="$2" sub="$3" toks="$4" mems="$5" cust="${6:-}" d="$T/$1"
  mkdir -p "$d"
  printf '{"result":%s}' "$toks" >"$d/tokens.json"
  printf '{"result":%s}' "$mems" >"$d/members.json"
  printf '%s\n' "$cust" >"$d/custodians"
  local out rc=0
  out="$(CF_ACCOUNT_ID=$ACCT KEYWARD_ALLOW_TOKEN_IDS="deploy1 minter1" KEYWARD_CUSTODIANS_FILE="$d/custodians" \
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
case_ token-minter 1 "Account API Tokens Write" "[$(tok mint9 active 'Account API Tokens Write')]" "[$OWNER]" "m-owner"
case_ pages-edit 1 "Pages Write" "[$(tok pg1 active 'Pages Write')]" "[$OWNER]" "m-owner"
case_ dns-edit 1 "DNS Write" "[$(tok dns1 active 'DNS Write')]" "[$OWNER]" "m-owner"
case_ disabled-token-ignored 0 "flags=0" "[$(tok old1 disabled 'Workers Scripts Write')]" "[$OWNER]" "m-owner"
case_ allowed-minter 0 "allowed holder" "[$(tok minter1 active 'Account API Tokens Write')]" "[$OWNER]" "m-owner"
case_ uncustodied-admin 1 "FLAG member m-owner" "[$DEPLOY]" "[$OWNER]" ""
case_ second-admin 1 "FLAG member m-2" "[$DEPLOY]" "[$OWNER,$(mem m-2 two@example.test 'Administrator')]" "m-owner"
case_ empty-members-is-blind 2 "members list is empty" "[$DEPLOY]" "[]" "m-owner"
case_ readonly-member 0 "flags=0" "[]" "[$OWNER,$READER]" "m-owner"

# Could-not-measure: a fixture without .result must exit 2, never 0.
mkdir -p "$T/broken" && echo '{}' >"$T/broken/tokens.json" && echo '{"result":[]}' >"$T/broken/members.json"
rc=0; CF_ACCOUNT_ID=$ACCT KEYWARD_AUDIT_FIXTURE_DIR="$T/broken" bash "$AUDIT" >/dev/null 2>&1 || rc=$?
if [[ "$rc" -eq 2 ]]; then ok "missing .result exits 2"; else bad "missing .result exited $rc"; fi

EXPECTED=13
if [[ "$fail" -ne 0 ]]; then printf '%s passed, %s failed\n' "$pass" "$fail"; exit 1; fi
if [[ "$pass" -lt "$EXPECTED" ]]; then printf 'anti-vacuity: %s < %s\n' "$pass" "$EXPECTED"; exit 1; fi
printf '%s passed, 0 failed\n' "$pass"
