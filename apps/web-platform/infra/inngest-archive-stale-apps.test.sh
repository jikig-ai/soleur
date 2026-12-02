#!/usr/bin/env bash
# Behavioural suite for inngest-archive-stale-apps.sh (#12742; plan
# knowledge-base/project/plans/2026-12-02-feat-inngest-archive-stale-apps-op-plan.md, Guard Contract
# Guards 1, 3 and 4, Test Scenarios "Hook suite").
#
# Schema pinned: inngest v1.53.0 (deleteApp, app(id:), createApp re-verified)
#
# SEAM. A `curl` stub on PATH is the transport boundary (never an env fixture above the guard code). It:
#   * compares the request's `.query` BYTE-FOR-BYTE with the four query literals written in THIS file
#     (Q_READ / Q_DELETE / Q_RESOLVE / Q_CREATE below, never read from the script) and rejects anything
#     else, and any body containing "ByName", by logging `forbidden_op` (every case asserts zero);
#   * rejects a target URL other than the private-net default the sourced registry probe resolves;
#   * appends `<operation> <variables>` to calls.log AT CALL TIME, so order and counts are observable;
#   * answers from per-case fixture files: <op>.<n>.json (n-th call of that op), <op>.<id>.json
#     (RestoreResolve by id), <op>.json, else the operation's captured default; <op>.<n>.rc makes the n-th
#     call exit with that code after logging it (curl exit 28 = timeout).
# A `logger` stub records `<tag><TAB><message>` so the one-marker-per-run contract is checked on every case.
#
# FIXTURE PROVENANCE. Response shapes were captured on 2026-12-02 from the pinned image
# inngest/inngest:v1.45.1 run LOCALLY, then replayed on inngest/inngest:v1.53.0 the same day with identical
# responses (`inngest start`, SQLite, two unreachable --sdk-url values; no
# production endpoint was contacted). Captured bodies, ids replaced by the synthesized ids below:
#   apps read     {"data":{"apps":[{"id":"…","name":"","url":"http://localhost:3000/api/inngest","error":"unreachable","functionCount":0}],"functions":[]}}
#   deleteApp     {"data":{"deleteApp":"<the id sent>"}}
#   app(id:) on an ARCHIVED row  {"data":{"app":{"id":"…","name":"","url":"http://localhost:3000/api/inngest","functionCount":0}}}
#   app(id:) unknown id          {"errors":[{"message":"sql: no rows in result set","path":["app"]}],"data":{"app":null}}
#   createApp, ping fails        {"errors":[{"message":"unreachable","path":["createApp"]}],"data":null}  (row IS restored, same id)
#   validation errors envelope   {"errors":[{"message":"Cannot query field …","extensions":{"code":"GRAPHQL_VALIDATION_FAILED"}}],"data":null}
# The public row's healthy shape (error null, functionCount > 0) was not captured (that needs a reachable
# SDK); it follows the same App type.
#
# ACCOUNTING. Behaviour cases and source mutants are counted separately and each must equal its declared
# floor (reported through printf + exit 1, never through the assertion helpers). Every source mutant is
# applied with sed to a scratch copy and must turn its target case RED.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "$SCRIPT_DIR" in
  "")      echo "FATAL: SCRIPT_DIR is empty" >&2; exit 2 ;;
  /|//|/.) echo "FATAL: SCRIPT_DIR resolves to the filesystem root; refusing" >&2; exit 2 ;;
  /*)      : ;;
  *)       echo "FATAL: SCRIPT_DIR is relative" >&2; exit 2 ;;
esac
SHIPPED="$SCRIPT_DIR/inngest-archive-stale-apps.sh"
PROBE="$SCRIPT_DIR/inngest-registry-probe.sh"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
RUNBOOK="$REPO_ROOT/knowledge-base/engineering/operations/runbooks/inngest-server.md"

# Canonical copy of plugins/soleur/test/test-helpers.sh's guard (the fixture-dir-operand-assert
# suite pins every tracked copy byte-identical).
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

ROOT=$(mktemp -d)
assert_fixture_dir "$ROOT"
trap 'rm -rf -- "$ROOT"' EXIT

PASS=0
FAIL=0
assert_eq() {
  local desc="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then echo "  PASS: $desc"; PASS=$((PASS + 1));
  else echo "  FAIL: $desc"; echo "    expected: $expected"; echo "    actual:   $actual"; FAIL=$((FAIL + 1)); fi
}
assert_contains() {
  local desc="$1" haystack="$2" needle="$3"
  if [[ "$haystack" == *"$needle"* ]]; then echo "  PASS: $desc"; PASS=$((PASS + 1));
  else echo "  FAIL: $desc — '$needle' not found in: $haystack"; FAIL=$((FAIL + 1)); fi
}
assert_absent() {
  local desc="$1" haystack="$2" needle="$3"
  if [[ "$haystack" != *"$needle"* ]]; then echo "  PASS: $desc"; PASS=$((PASS + 1));
  else echo "  FAIL: $desc — '$needle' present in: $haystack"; FAIL=$((FAIL + 1)); fi
}

# Helper SELF-TEST: each helper is driven once with a FALSE and once with a TRUE condition and must move
# the counters the right way. Verdict through printf + exit, never through the helpers under test.
_st_pass=$PASS _st_fail=$FAIL
assert_eq "selftest: mismatch" "a" "b" >/dev/null
assert_contains "selftest: absent needle" "haystack" "needle" >/dev/null
assert_absent "selftest: present needle" "haystack" "stack" >/dev/null
if (( FAIL != _st_fail + 3 || PASS != _st_pass )); then
  printf 'HELPER SELF-TEST: a false condition did not register as FAIL\n' >&2; exit 1
fi
assert_eq "selftest: match" "a" "a" >/dev/null
assert_contains "selftest: present needle" "haystack" "stack" >/dev/null
assert_absent "selftest: absent needle" "haystack" "needle" >/dev/null
if (( PASS != _st_pass + 3 || FAIL != _st_fail + 3 )); then
  printf 'HELPER SELF-TEST: a true condition did not register as PASS\n' >&2; exit 1
fi
PASS=$_st_pass FAIL=$_st_fail

# ---- the four allowlisted operations, written literally (Guard 3) ------------------------------------------
# shellcheck disable=SC2016
Q_READ='query ArchiveStaleAppsRead { apps { id name url error functionCount } functions { id } }'
# shellcheck disable=SC2016
Q_DELETE='mutation ArchiveStaleApp($id: String!) { deleteApp(id: $id) }'
# shellcheck disable=SC2016
Q_RESOLVE='query RestoreResolve($id: UUID!) { app(id: $id) { id name url functionCount } }'
# shellcheck disable=SC2016
Q_CREATE='mutation RestoreStaleApp($url: String!) { createApp(input: { url: $url }) { id } }'
GQL_DEFAULT="http://10.0.1.40:8288/v0/gql"

# Synthesized ids (cq-test-fixtures-synthesized-only).
PUB_ID="5b0c6f3e-0000-4000-8000-000000000001"
S10_ID="5b0c6f3e-0000-4000-8000-0000000000a0"
SLH_ID="5b0c6f3e-0000-4000-8000-0000000000b0"
OTH_ID="5b0c6f3e-0000-4000-8000-0000000000c0"
ALT_ID="5b0c6f3e-0000-4000-8000-0000000000d0"
U_PUB="https://app.soleur.ai/api/inngest"
U_S10="http://10.0.1.10:3000/api/inngest"
U_SLH="http://localhost:3000/api/inngest"

ALL_REASONS="bad_mode bad_ids restore_ids_unexpected dependency_missing read_failed gql_errors malformed unexpected_app public_missing duplicate_public duplicate_url public_row_error public_row_empty not_placeholder owns_functions not_stale delete_failed stale_remaining functions_changed public_functions_changed postcheck_unreadable restore_id_unresolved restore_url_not_allowlisted restore_failed internal"

# ---- stubs -------------------------------------------------------------------------------------------------
BIN="$ROOT/bin"
mkdir -p "$BIN"
cat > "$BIN/curl" <<'STUB'
#!/usr/bin/env bash
d="${STUB_DIR:?}"
body="" prev="" last=""
for a in "$@"; do
  if [ "$prev" = "--data-binary" ]; then body="$a"; fi
  prev="$a"; last="$a"
done
qj=$(printf '%s' "$body" | jq -c '.query' 2>/dev/null)
op=""
if [ "$qj" = "$(jq -nc --arg q "$STUB_Q_READ" '$q')" ]; then op=ArchiveStaleAppsRead
elif [ "$qj" = "$(jq -nc --arg q "$STUB_Q_DELETE" '$q')" ]; then op=ArchiveStaleApp
elif [ "$qj" = "$(jq -nc --arg q "$STUB_Q_RESOLVE" '$q')" ]; then op=RestoreResolve
elif [ "$qj" = "$(jq -nc --arg q "$STUB_Q_CREATE" '$q')" ]; then op=RestoreStaleApp
fi
case "$body" in *ByName*) op="" ;; esac
if [ "$last" != "$STUB_GQL_URL" ]; then op=""; fi
if [ -z "$op" ]; then
  printf 'forbidden_op %s\n' "$body" >> "$d/calls.log"
  printf '{"errors":[{"message":"forbidden by stub"}],"data":null}'
  exit 0
fi
vars=$(printf '%s' "$body" | jq -c '.variables' 2>/dev/null)
printf '%s %s\n' "$op" "$vars" >> "$d/calls.log"
n=$(grep -c "^$op " "$d/calls.log")
if [ -f "$d/$op.$n.rc" ]; then exit "$(cat "$d/$op.$n.rc")"; fi
vid=$(printf '%s' "$vars" | jq -r '.id // empty' 2>/dev/null)
case "$vid" in *[!0-9a-f-]*) vid="" ;; esac
if [ -f "$d/$op.$n.json" ]; then cat "$d/$op.$n.json"
elif [ -n "$vid" ] && [ -f "$d/$op.$vid.json" ]; then cat "$d/$op.$vid.json"
elif [ -f "$d/$op.json" ]; then cat "$d/$op.json"
else
  case "$op" in
    ArchiveStaleApp) jq -nc --arg id "$vid" '{data: {deleteApp: $id}}' ;;
    RestoreStaleApp) printf '{"errors":[{"message":"unreachable","path":["createApp"]}],"data":null}' ;;
    RestoreResolve) printf '{"errors":[{"message":"sql: no rows in result set","path":["app"]}],"data":{"app":null}}' ;;
    *) printf '{"errors":[{"message":"stub: no fixture"}],"data":null}' ;;
  esac
fi
STUB
cat > "$BIN/logger" <<'STUB'
#!/usr/bin/env bash
if [ "${1:-}" = "-t" ]; then printf '%s\t%s\n' "${2:-}" "${3:-}" >> "${STUB_DIR:?}/logger.log"
else printf 'UNTAGGED\t%s\n' "$*" >> "${STUB_DIR:?}/logger.log"; fi
STUB
chmod +x "$BIN/curl" "$BIN/logger"

# ---- fixture builders --------------------------------------------------------------------------------------
row() {   # id name url error-json functionCount-json
  jq -nc --arg id "$1" --arg name "$2" --arg url "$3" --argjson error "$4" --argjson fc "$5" \
    '{id: $id, name: $name, url: $url, error: $error, functionCount: $fc}'
}
read_body() {   # <rows...> -- with FNS functions (default 3)
  local fns="${FNS:-3}"
  jq -nc --argjson n "$fns" --arg pfx "${FN_PREFIX:-fn}" '{data: {apps: $ARGS.positional | map(fromjson), functions: [range(0; $n) | {id: "\($pfx)-\(.)"}]}}' --args "$@"
}
PUB_ROW=$(row "$PUB_ID" soleur "$U_PUB" null 3)
S10_ROW=$(row "$S10_ID" "" "$U_S10" '"unreachable"' 0)
SLH_ROW=$(row "$SLH_ID" "" "$U_SLH" '"unreachable"' 0)
fx() { assert_fixture_dir "$CASE_DIR"; printf '%s' "$2" > "$CASE_DIR/$1"; }
resolve_body() {   # id name url fc
  jq -nc --arg id "$1" --arg name "$2" --arg url "$3" --argjson fc "$4" '{data: {app: {id: $id, name: $name, url: $url, functionCount: $fc}}}'
}
ERRORS_BODY='{"errors":[{"message":"FATAL password for postgres://u:p@db.example.invalid:5432/x"}],"data":null}'

# ---- runner ------------------------------------------------------------------------------------------------
CASES=0
MUTANTS=0
MUTANT_RUN=0
TARGET=""
CASE_DIR=""
OBSERVED="$ROOT/observed-reasons.txt"
: > "$OBSERVED"
run_case() {
  CASES=$((CASES + 1))
  CASE_DIR="$ROOT/case-$CASES-$MUTANTS-$MUTANT_RUN"
  assert_fixture_dir "$CASE_DIR"
  rm -rf -- "$CASE_DIR"
  mkdir -p "$CASE_DIR"
  echo "CASE: $1"
  "$1"
}
U='@unset'
run_hook() {   # <mode|@unset> <hook|@unset> <ids|@unset>
  local target="${TARGET:-$SHIPPED}"
  assert_fixture_dir "$CASE_DIR"
  : > "$CASE_DIR/calls.log"; : > "$CASE_DIR/logger.log"
  local -a e=("PATH=$BIN:$PATH" "HOME=$CASE_DIR" "STUB_DIR=$CASE_DIR" "STUB_GQL_URL=$GQL_DEFAULT"
              "STUB_Q_READ=$Q_READ" "STUB_Q_DELETE=$Q_DELETE" "STUB_Q_RESOLVE=$Q_RESOLVE" "STUB_Q_CREATE=$Q_CREATE"
              "INNGEST_LINK_ENV_FILE=$CASE_DIR/absent-link.env")
  [ "$1" != "$U" ] && e+=("INNGEST_ARCHIVE_MODE=$1")
  [ "$2" != "$U" ] && e+=("INNGEST_ARCHIVE_HOOK=$2")
  [ "$3" != "$U" ] && e+=("INNGEST_ARCHIVE_RESTORE_IDS=$3")
  RC=0
  OUT=$(env -i "${e[@]}" bash "$target" 2>"$CASE_DIR/stderr.txt") || RC=$?
  ERR=$(cat "$CASE_DIR/stderr.txt")
  LOGS=$(cat "$CASE_DIR/logger.log")
  CALLS_N=$(grep -c . "$CASE_DIR/calls.log" || true)
  MUT_N=$(grep -cE '^(ArchiveStaleApp|RestoreStaleApp) ' "$CASE_DIR/calls.log" || true)
  DEL_N=$(grep -c '^ArchiveStaleApp ' "$CASE_DIR/calls.log" || true)
  CRE_N=$(grep -c '^RestoreStaleApp ' "$CASE_DIR/calls.log" || true)
  READS_N=$(grep -c '^ArchiveStaleAppsRead ' "$CASE_DIR/calls.log" || true)
  FORB_N=$(grep -c '^forbidden_op' "$CASE_DIR/calls.log" || true)
  if [ "$MUTANT_RUN" = 0 ]; then grep -oE ' reason=[a-z_]+' <<<"$OUT" | sed 's/^ reason=//' >> "$OBSERVED"; fi
  contract
}
HOOK="inngest-archive-stale-apps"
MARKER_RE='^inngest-archive-stale-apps	SOLEUR_INNGEST_ARCHIVE_STALE_APPS mode=[a-z-]+ outcome=[a-z_]+ reason=[a-z_]+ selected=[0-9]+ archived=([0-9a-f,-]+|none) fns_before=([0-9]+|na) fns_after=([0-9]+|na) public_fns=([0-9]+|na)$'
LINE_RE='^inngest-archive-stale-apps: (REFUSED|PARTIAL|POSTCHECK_FAILED|FAILED) mode=[a-z-]+ reason=[a-z_]+( rc=[0-9]+ line=[0-9]+)?( archived=[^ ]+)?( restored=[^ ]+)?( missing=[^ ]+)?( restore_ids=[0-9a-f,-]+)?$'
contract() {   # asserted on EVERY run (AC5, AC6, Guard 3)
  assert_eq "stderr is empty" "" "$ERR"
  assert_eq "zero forbidden_op calls" "0" "$FORB_N"
  assert_eq "exactly one logger line, and it is the marker" "1:1" \
    "$(grep -c . "$CASE_DIR/logger.log" || true):$(grep -cE "$MARKER_RE" "$CASE_DIR/logger.log" || true)"
  if [ "$RC" = 0 ]; then
    assert_eq "success stdout is ONE pure JSON object" "1:true" \
      "$(grep -c . <<<"$OUT" || true):$(jq -e 'type == "object"' <<<"$OUT" 2>/dev/null || echo false)"
  else
    assert_eq "non-success exits exactly 1" "1" "$RC"
    assert_eq "non-success stdout is ONE fixed-token line" "1:1" \
      "$(grep -c . <<<"$OUT" || true):$(grep -cE "$LINE_RE" <<<"$OUT" || true)"
  fi
}
expect_ok() {   # <outcome>
  assert_eq "exit 0" "0" "$RC"
  assert_eq "outcome=$1" "$1" "$(jq -r '.outcome' <<<"$OUT" 2>/dev/null)"
  assert_contains "marker outcome=$1 reason=none" "$LOGS" "outcome=$1 reason=none "
}
expect_fail() {   # <STATUS> <reason>
  local o
  case "$1" in REFUSED) o=refused ;; PARTIAL) o=partial ;; POSTCHECK_FAILED) o=postcheck_failed ;; *) o=failed ;; esac
  assert_eq "exit 1" "1" "$RC"
  assert_eq "status/reason $1 $2" "$1 $2" "$(sed -nE 's/^inngest-archive-stale-apps: ([A-Z_]+) mode=[a-z-]+ reason=([a-z_]+).*/\1 \2/p' <<<"$OUT")"
  assert_contains "marker outcome=$o reason=$2" "$LOGS" "outcome=$o reason=$2 "
}
no_mutation() { assert_eq "ZERO mutation calls" "0" "$MUT_N"; }
no_curl() { assert_eq "ZERO curl calls of any kind" "0" "$CALLS_N"; }

# ---- scratch copies ----------------------------------------------------------------------------------------
scratch() {   # <dir> [with-probe=1]: copy the script (and the probe) into a fresh dir; prints the script path
  local dir="$1"
  assert_fixture_dir "$dir"
  rm -rf -- "$dir"; mkdir -p "$dir"
  cp "$SHIPPED" "$dir/inngest-archive-stale-apps.sh"
  if [ "${2:-1}" = 1 ]; then cp "$PROBE" "$dir/inngest-registry-probe.sh"; fi
}
byname_hits() {   # static scan, full-line and trailing comments stripped (Guard 3 backstop)
  sed -E -e 's/^[[:space:]]*#.*$//' -e 's/[[:space:]]#.*$//' "$1" | grep -c 'deleteAppByName' || true
}

# ============================================================================================================
# Behaviour cases
# ============================================================================================================
canon() { fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"; fx ArchiveStaleAppsRead.2.json "$(read_body "$PUB_ROW")"; }

case_dry_canonical() {
  canon
  run_hook dry-run "$HOOK" "$U"
  expect_ok would_archive
  no_mutation
  assert_eq "one read" "1" "$READS_N"
  assert_eq "selected = both stale rows, constant order" "$S10_ID@$U_S10,$SLH_ID@$U_SLH" "$(jq -r '[.selected[] | "\(.id)@\(.url)"] | join(",")' <<<"$OUT")"
  assert_eq "public + functions_total" "$PUB_ID 3 3" "$(jq -r '"\(.public.id) \(.public.function_count) \(.functions_total)"' <<<"$OUT")"
  assert_contains "marker counts" "$LOGS" "mode=dry-run outcome=would_archive reason=none selected=2 archived=none fns_before=3 fns_after=na public_fns=3"
}
case_dry_nothing() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW")"
  run_hook dry-run "$HOOK" "$U"
  expect_ok nothing_to_archive
  no_mutation
  assert_eq "selected empty" "0" "$(jq -r '.selected | length' <<<"$OUT")"
}
case_apply_canonical() {
  canon
  run_hook apply "$HOOK" "$U"
  expect_ok archived
  assert_eq "two deleteApp calls, by id, in order" "ArchiveStaleApp {\"id\":\"$S10_ID\"}|ArchiveStaleApp {\"id\":\"$SLH_ID\"}" \
    "$(grep '^ArchiveStaleApp ' "$CASE_DIR/calls.log" | paste -sd'|')"
  assert_eq "two reads (Guard 4 row 5)" "2" "$READS_N"
  assert_eq "call order read,del,del,read" "ArchiveStaleAppsRead ArchiveStaleApp ArchiveStaleApp ArchiveStaleAppsRead" "$(cut -d' ' -f1 "$CASE_DIR/calls.log" | paste -sd' ')"
  assert_eq "archived lists both" "$S10_ID@$U_S10,$SLH_ID@$U_SLH" "$(jq -r '[.archived[] | "\(.id)@\(.url)"] | join(",")' <<<"$OUT")"
  assert_eq "restore_ids csv" "$S10_ID,$SLH_ID" "$(jq -r '.restore_ids' <<<"$OUT")"
  assert_eq "function totals before/after" "3 3" "$(jq -r '"\(.functions_total_before) \(.functions_total_after)"' <<<"$OUT")"
  assert_contains "marker" "$LOGS" "mode=apply outcome=archived reason=none selected=2 archived=$S10_ID,$SLH_ID fns_before=3 fns_after=3 public_fns=3"
}
case_apply_only_localhost() {   # also harness row (c)
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$SLH_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(read_body "$PUB_ROW")"
  run_hook apply "$HOOK" "$U"
  expect_ok archived
  assert_eq "one deleteApp, the localhost id" "ArchiveStaleApp {\"id\":\"$SLH_ID\"}" "$(grep '^ArchiveStaleApp ' "$CASE_DIR/calls.log")"
}
case_apply_nothing() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW")"
  run_hook apply "$HOOK" "$U"
  expect_ok nothing_to_archive
  no_mutation
  assert_eq "restore_ids empty" "" "$(jq -r '.restore_ids' <<<"$OUT")"
}
case_apply_nothing_public_error() {
  fx ArchiveStaleAppsRead.json "$(read_body "$(row "$PUB_ID" soleur "$U_PUB" '"unreachable"' 3)")"
  run_hook apply "$HOOK" "$U"
  expect_fail REFUSED public_row_error
  no_mutation
}
# --- Guard 1 ---
case_g1_public_missing() {
  fx ArchiveStaleAppsRead.json "$(read_body "$S10_ROW" "$SLH_ROW")"
  run_hook apply "$HOOK" "$U"; expect_fail REFUSED public_missing; no_mutation
}
case_g1_owns_functions() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$(row "$S10_ID" "" "$U_S10" '"unreachable"' 1)" "$SLH_ROW")"
  run_hook apply "$HOOK" "$U"; expect_fail REFUSED owns_functions; no_mutation
}
case_g1_not_placeholder() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$S10_ROW" "$(row "$SLH_ID" soleur "$U_SLH" '"unreachable"' 0)")"
  run_hook apply "$HOOK" "$U"; expect_fail REFUSED not_placeholder
  assert_eq "ZERO mutation calls (the compliant first row is NOT archived)" "0" "$MUT_N"
}
case_g1_gql_errors() {
  fx ArchiveStaleAppsRead.json "$(jq -c --argjson d "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")" '. + {data: $d.data}' <<<"$ERRORS_BODY")"
  run_hook apply "$HOOK" "$U"; expect_fail REFUSED gql_errors; no_mutation
  assert_absent "GraphQL message absent from stdout" "$OUT" "password"
  assert_absent "GraphQL message absent from the marker" "$LOGS" "password"
  assert_absent "DSN absent from stdout+marker" "$OUT $LOGS" "postgres://"
}
case_g1_unexpected_app() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW" "$(row "$OTH_ID" "" "http://10.0.1.11:3000/api/inngest" '"unreachable"' 0)")"
  run_hook apply "$HOOK" "$U"; expect_fail REFUSED unexpected_app; no_mutation
}
_bad_mode() { canon; run_hook "$1" "$HOOK" "$U"; expect_fail REFUSED bad_mode; no_curl; assert_contains "raw mode never echoed" "$OUT" " mode=invalid "; }
case_g1_bad_mode_unset() { _bad_mode "$U"; }
case_g1_bad_mode_upper() { _bad_mode APPLY; }
case_g1_bad_mode_trailing_space() { _bad_mode "apply "; }
case_g1_bad_mode_dryrun() { _bad_mode dryrun; }
case_g1_not_stale_null() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$(row "$S10_ID" "" "$U_S10" null 0)" "$SLH_ROW")"
  run_hook apply "$HOOK" "$U"; expect_fail REFUSED not_stale; no_mutation
}
case_g1_not_stale_empty() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$S10_ROW" "$(row "$SLH_ID" "" "$U_SLH" '""' 0)")"
  run_hook apply "$HOOK" "$U"; expect_fail REFUSED not_stale; no_mutation
}
case_g1_public_row_error() {
  fx ArchiveStaleAppsRead.json "$(read_body "$(row "$PUB_ID" soleur "$U_PUB" '"unreachable"' 3)" "$S10_ROW" "$SLH_ROW")"
  run_hook apply "$HOOK" "$U"; expect_fail REFUSED public_row_error; no_mutation
}
case_g1_public_row_empty_count() {
  fx ArchiveStaleAppsRead.json "$(read_body "$(row "$PUB_ID" soleur "$U_PUB" null 0)" "$S10_ROW" "$SLH_ROW")"
  run_hook apply "$HOOK" "$U"; expect_fail REFUSED public_row_empty; no_mutation
}
case_g1_public_row_empty_functions() {
  fx ArchiveStaleAppsRead.json "$(FNS=0 read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  run_hook apply "$HOOK" "$U"; expect_fail REFUSED public_row_empty; no_mutation
}
case_g1_read_timeout() {
  canon; fx ArchiveStaleAppsRead.1.rc 28
  run_hook apply "$HOOK" "$U"; expect_fail REFUSED read_failed; no_mutation
}
case_g1_uppercase_id() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$(row "5B0C6F3E-0000-4000-8000-0000000000A0" "" "$U_S10" '"unreachable"' 0)" "$SLH_ROW")"
  run_hook apply "$HOOK" "$U"; expect_fail REFUSED malformed; no_mutation
}
case_g1_injected_count() {
  local inj
  inj=$(jq -nc --arg v "a[\$(touch $CASE_DIR/pwned)]" '$v')
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$(row "$S10_ID" "" "$U_S10" '"unreachable"' "$inj")" "$SLH_ROW")"
  run_hook apply "$HOOK" "$U"; expect_fail REFUSED malformed; no_mutation
  assert_eq "server-supplied expression was never evaluated" "absent" "$([ -e "$CASE_DIR/pwned" ] && echo present || echo absent)"
}
case_g1_apps_not_array() {
  fx ArchiveStaleAppsRead.json '{"data":{"apps":{},"functions":[]}}'
  run_hook dry-run "$HOOK" "$U"; expect_fail REFUSED malformed; no_mutation
}
case_g1_hook_missing() { canon; run_hook apply "$U" "$U"; expect_fail REFUSED bad_mode; no_curl; }
case_g1_hook_other() { canon; run_hook apply inngest-rearm-reminders "$U"; expect_fail REFUSED bad_mode; no_curl; }
case_g1_body_empty_object() { canon; run_hook "$U" "$U" "$U"; expect_fail REFUSED bad_mode; no_curl; }
case_g1_body_capture_mode() { canon; run_hook capture "$U" "$U"; expect_fail REFUSED bad_mode; no_curl; }
case_duplicate_url() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$S10_ROW" "$(row "$ALT_ID" "" "$U_S10" '"unreachable"' 0)" "$SLH_ROW")"
  run_hook apply "$HOOK" "$U"; expect_fail REFUSED duplicate_url; no_mutation
}
case_duplicate_public() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$(row "$ALT_ID" soleur "$U_PUB" null 3)" "$S10_ROW")"
  run_hook dry-run "$HOOK" "$U"; expect_fail REFUSED duplicate_public; no_mutation
}
case_h_every_read_before() {   # harness (a): the postcheck must really read the second response
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  run_hook apply "$HOOK" "$U"; expect_fail POSTCHECK_FAILED stale_remaining
  assert_eq "two deletes happened" "2" "$DEL_N"
}
case_h_reverse_order() {   # harness (b): public last, different function ids at the same count
  fx ArchiveStaleAppsRead.1.json "$(read_body "$SLH_ROW" "$S10_ROW" "$PUB_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(FN_PREFIX=other read_body "$PUB_ROW")"
  run_hook apply "$HOOK" "$U"; expect_ok archived
  assert_eq "both archived" "2" "$(jq -r '.archived | length' <<<"$OUT")"
}
# --- Guard 3 ---
case_g3_stub_rejects() {   # instrument self-test: the stub must reject what the hook must never send
  local e=("STUB_DIR=$CASE_DIR" "STUB_GQL_URL=$GQL_DEFAULT" "STUB_Q_READ=$Q_READ" "STUB_Q_DELETE=$Q_DELETE" "STUB_Q_RESOLVE=$Q_RESOLVE" "STUB_Q_CREATE=$Q_CREATE")
  : > "$CASE_DIR/calls.log"
  env "${e[@]}" "$BIN/curl" -s --data-binary "$(jq -nc --arg q 'mutation X { deleteAppByName(name: "") }' '{query: $q}')" "$GQL_DEFAULT" >/dev/null
  env "${e[@]}" "$BIN/curl" -s --data-binary "$(jq -nc --arg q "$Q_READ " '{query: $q}')" "$GQL_DEFAULT" >/dev/null
  env "${e[@]}" "$BIN/curl" -s --data-binary "$(jq -nc --arg q "$Q_READ" '{query: $q, variables: {}}')" "http://10.0.1.40:8288/v0/other" >/dev/null
  env "${e[@]}" "$BIN/curl" -s --data-binary "$(jq -nc --arg q "$Q_READ" '{query: $q, variables: {}}')" "$GQL_DEFAULT" >/dev/null
  assert_eq "by-name, byte-different and off-target requests are forbidden_op; the literal passes" "3:1" \
    "$(grep -c '^forbidden_op' "$CASE_DIR/calls.log"):$(grep -c '^ArchiveStaleAppsRead ' "$CASE_DIR/calls.log")"
}
case_g3_static_and_apply() {
  local t="${TARGET:-$SHIPPED}"
  assert_eq "no by-name mutation outside comments" "0" "$(byname_hits "$t")"
  assert_eq "exactly two named mutations (AC3)" "'mutation ArchiveStaleApp 'mutation RestoreStaleApp " \
    "$(grep -oE "'mutation [A-Za-z]+" "$t" | sort -u | tr '\n' ' ')"
  assert_eq "grep -c \"'mutation \" is 2" "2" "$(grep -c "'mutation " "$t")"
  canon
  run_hook apply "$HOOK" "$U"; expect_ok archived
}
case_g3_repo_static() {
  assert_eq "shipped script never names the joined by-name token, comments included (AC3)" "0" "$(grep -c 'deleteAppByName' "$SHIPPED" || true)"
  local hits
  hits=$(git -C "$REPO_ROOT" grep -l deleteAppByName -- ':!knowledge-base' ':!*inngest-archive-stale-apps.test.sh' ':!*cutover-inngest-workflow.test.sh' 2>/dev/null || true)
  assert_eq "git grep finds no by-name delete outside the allowed files (AC3)" "" "$hits"
}
case_g3_comment_harness() {   # must-PASS: comments naming the forbidden token stay green
  local d="$ROOT/g3-harness"
  scratch "$d"
  sed -i -e '1a # NEVER deleteAppByName' -e "s/^readonly DELETE_M=.*\$/&  # never deleteAppByName/" "$d/inngest-archive-stale-apps.sh"
  assert_eq "harness comments were inserted" "2" "$(grep -c 'deleteAppByName' "$d/inngest-archive-stale-apps.sh")"
  TARGET="$d/inngest-archive-stale-apps.sh" case_g3_static_and_apply
}
# --- Guard 4 ---
case_g4_stale_remaining() {
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(read_body "$PUB_ROW" "$SLH_ROW")"
  run_hook apply "$HOOK" "$U"; expect_fail POSTCHECK_FAILED stale_remaining
  assert_contains "rollback ids printed" "$OUT" " restore_ids=$S10_ID,$SLH_ID"
  assert_contains "archived printed" "$OUT" " archived=$S10_ID@$U_S10,$SLH_ID@$U_SLH"
}
case_g4_functions_changed() {
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(FNS=2 read_body "$PUB_ROW")"
  run_hook apply "$HOOK" "$U"; expect_fail POSTCHECK_FAILED functions_changed
  assert_absent "no rollback line on functions_changed (Guard 4 row 7)" "$OUT" "restore_ids="
  assert_contains "marker fns_after" "$LOGS" "fns_before=3 fns_after=2 "
}
case_g4_public_functions_changed() {
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(read_body "$(row "$PUB_ID" soleur "$U_PUB" null 4)")"
  run_hook apply "$HOOK" "$U"; expect_fail POSTCHECK_FAILED public_functions_changed
  assert_absent "no rollback line" "$OUT" "restore_ids="
}
case_g4_postcheck_unreadable() {
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleAppsRead.2.json "$ERRORS_BODY"
  run_hook apply "$HOOK" "$U"; expect_fail POSTCHECK_FAILED postcheck_unreadable
  assert_absent "no rollback line" "$OUT" "restore_ids="
  assert_absent "no GraphQL text" "$OUT $LOGS" "password"
}
case_g4_partial_timeout() {   # second delete times out AFTER the server wrote; the re-read decides
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(read_body "$PUB_ROW")"
  fx ArchiveStaleApp.2.rc 28
  run_hook apply "$HOOK" "$U"; expect_fail PARTIAL delete_failed
  assert_contains "BOTH ids archived (from the re-read, not the counter)" "$OUT" " archived=$S10_ID@$U_S10,$SLH_ID@$U_SLH restore_ids=$S10_ID,$SLH_ID"
}
case_g4_public_error_refreshed() {   # harness: must PASS
  fx ArchiveStaleAppsRead.1.json "$(read_body "$(row "$PUB_ID" soleur "$U_PUB" '""' 3)" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(read_body "$PUB_ROW")"
  run_hook apply "$HOOK" "$U"; expect_ok archived
}
case_partial_errors_envelope() {
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(read_body "$PUB_ROW" "$SLH_ROW")"
  fx ArchiveStaleApp.2.json '{"errors":[{"message":"invalid UUID length: 10","path":["deleteApp"]}],"data":null}'
  run_hook apply "$HOOK" "$U"; expect_fail PARTIAL delete_failed
  assert_contains "first id only" "$OUT" " archived=$S10_ID@$U_S10 restore_ids=$S10_ID"
  assert_absent "GraphQL message absent" "$OUT $LOGS" "UUID length"
}
case_partial_unreadable() {
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleApp.2.rc 28
  fx ArchiveStaleAppsRead.2.rc 28
  run_hook apply "$HOOK" "$U"; expect_fail PARTIAL delete_failed
  assert_contains "confirmed + unknown ids handed to restore" "$OUT" " archived=$S10_ID@$U_S10,$SLH_ID@$U_SLH restore_ids=$S10_ID,$SLH_ID"
}
case_partial_first_delete_fails() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleApp.1.json '{"errors":[{"message":"boom"}],"data":null}'
  run_hook apply "$HOOK" "$U"; expect_fail PARTIAL delete_failed
  assert_eq "stopped at the first failure" "1" "$DEL_N"
  assert_absent "nothing archived: no rollback line" "$OUT" "restore_ids="
}
# --- restore ---
restore_fixtures() {   # resolve fixtures for both stale ids (archived rows still resolve)
  fx "RestoreResolve.$S10_ID.json" "$(resolve_body "$S10_ID" "" "$U_S10" 0)"
  fx "RestoreResolve.$SLH_ID.json" "$(resolve_body "$SLH_ID" "" "$U_SLH" 0)"
}
case_restore_both() {
  restore_fixtures
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  run_hook restore "$HOOK" " $S10_ID , $SLH_ID "
  expect_ok restored
  assert_eq "two createApp calls; variables are the constants byte-for-byte" \
    "RestoreStaleApp {\"url\":\"$U_S10\"}|RestoreStaleApp {\"url\":\"$U_SLH\"}" "$(grep '^RestoreStaleApp ' "$CASE_DIR/calls.log" | paste -sd'|')"
  assert_eq "no deleteApp in a restore" "0" "$DEL_N"
  assert_eq "restored, id_match=yes" "$S10_ID@$U_S10:yes,$SLH_ID@$U_SLH:yes" "$(jq -r '[.restored[] | "\(.id)@\(.url):\(.id_match)"] | join(",")' <<<"$OUT")"
  assert_eq "already_active empty" "0" "$(jq -r '.already_active | length' <<<"$OUT")"
}
case_restore_id_mismatch() {
  restore_fixtures
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(read_body "$PUB_ROW" "$(row "$ALT_ID" "" "$U_S10" '"unreachable"' 0)")"
  run_hook restore "$HOOK" "$S10_ID"
  expect_ok restored
  assert_eq "id_match=no is reported, not a failure" "$ALT_ID@$U_S10:no" "$(jq -r '[.restored[] | "\(.id)@\(.url):\(.id_match)"] | join(",")' <<<"$OUT")"
}
case_restore_public_id() {
  fx "RestoreResolve.$PUB_ID.json" "$(resolve_body "$PUB_ID" soleur "$U_PUB" 3)"
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW")"
  run_hook restore "$HOOK" "$PUB_ID"; expect_fail REFUSED restore_url_not_allowlisted; no_mutation
}
case_restore_already_active() {
  restore_fixtures
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$S10_ROW")"
  run_hook restore "$HOOK" "$S10_ID"; expect_ok restored; no_mutation
  assert_eq "skipped as already_active" "$S10_ID@$U_S10" "$(jq -r '[.already_active[] | "\(.id)@\(.url)"] | join(",")' <<<"$OUT")"
}
_bad_ids() { canon; run_hook restore "$HOOK" "$1"; expect_fail REFUSED bad_ids; no_curl; }
case_restore_bad_ids_malformed() { _bad_ids "not-a-uuid"; }
case_restore_bad_ids_empty() { _bad_ids ""; }
case_restore_bad_ids_unset() { _bad_ids "$U"; }
case_restore_bad_ids_duplicate() { _bad_ids "$S10_ID,$S10_ID"; }
case_restore_bad_ids_three() { _bad_ids "$S10_ID,$SLH_ID,$ALT_ID"; }
case_restore_bad_ids_newline() { _bad_ids "$S10_ID"$'\n'"not-a-uuid"; }
case_restore_bad_ids_upper() { _bad_ids "5B0C6F3E-0000-4000-8000-0000000000A0"; }
case_restore_bad_ids_trailing_comma() { _bad_ids "$S10_ID,"; }
case_restore_unresolved() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW")"
  run_hook restore "$HOOK" "$OTH_ID"; expect_fail REFUSED restore_id_unresolved; no_mutation
}
case_restore_failed_missing() {
  restore_fixtures
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(read_body "$PUB_ROW" "$S10_ROW")"
  run_hook restore "$HOOK" "$S10_ID,$SLH_ID"; expect_fail POSTCHECK_FAILED restore_failed
  assert_contains "restored + missing named" "$OUT" " restored=$S10_ID@$U_S10 missing=$U_SLH"
  assert_absent "no restore_ids on a restore" "$OUT" "restore_ids="
}
case_restore_public_errored_proceeds() {   # R6
  restore_fixtures
  local pe; pe=$(row "$PUB_ID" soleur "$U_PUB" '"unreachable"' 3)
  fx ArchiveStaleAppsRead.1.json "$(read_body "$pe")"
  fx ArchiveStaleAppsRead.2.json "$(read_body "$pe" "$SLH_ROW")"
  run_hook restore "$HOOK" "$SLH_ID"; expect_ok restored
  assert_eq "one createApp" "1" "$CRE_N"
}
case_restore_create_timeout() {
  restore_fixtures
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(read_body "$PUB_ROW" "$SLH_ROW")"
  fx RestoreStaleApp.1.rc 28
  run_hook restore "$HOOK" "$SLH_ID"; expect_ok restored
}
case_restore_url_case() {
  fx "RestoreResolve.$S10_ID.json" "$(resolve_body "$S10_ID" "" "HTTP://10.0.1.10:3000/api/inngest" 0)"
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW")"
  run_hook restore "$HOOK" "$S10_ID"; expect_fail REFUSED restore_url_not_allowlisted; no_mutation
}
case_restore_url_slash() {
  fx "RestoreResolve.$SLH_ID.json" "$(resolve_body "$SLH_ID" "" "$U_SLH/" 0)"
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW")"
  run_hook restore "$HOOK" "$SLH_ID"; expect_fail REFUSED restore_url_not_allowlisted; no_mutation
}
case_restore_not_placeholder() {
  fx "RestoreResolve.$SLH_ID.json" "$(resolve_body "$SLH_ID" soleur "$U_SLH" 0)"
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW")"
  run_hook restore "$HOOK" "$SLH_ID"; expect_fail REFUSED not_placeholder; no_mutation
}
case_restore_owns_functions() {
  fx "RestoreResolve.$SLH_ID.json" "$(resolve_body "$SLH_ID" "" "$U_SLH" 2)"
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW")"
  run_hook restore "$HOOK" "$SLH_ID"; expect_fail REFUSED owns_functions; no_mutation
}
case_restore_duplicate_url() {
  restore_fixtures
  fx "RestoreResolve.$ALT_ID.json" "$(resolve_body "$ALT_ID" "" "$U_S10" 0)"
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW")"
  run_hook restore "$HOOK" "$S10_ID,$ALT_ID"; expect_fail REFUSED duplicate_url; no_mutation
}
case_restore_unexpected_app() {
  restore_fixtures
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$(row "$OTH_ID" "" "http://10.0.1.11:3000/api/inngest" '"unreachable"' 0)")"
  run_hook restore "$HOOK" "$S10_ID"; expect_fail REFUSED unexpected_app; no_mutation
}
case_ids_unexpected_dry() { canon; run_hook dry-run "$HOOK" "$S10_ID"; expect_fail REFUSED restore_ids_unexpected; no_curl; }
case_ids_unexpected_apply() { canon; run_hook apply "$HOOK" "$S10_ID"; expect_fail REFUSED restore_ids_unexpected; no_curl; }
case_dependency_missing() {
  local d="$ROOT/nodep"
  scratch "$d" 0
  canon
  TARGET="$d/inngest-archive-stale-apps.sh" run_hook apply "$HOOK" "$U"
  expect_fail REFUSED dependency_missing; no_curl
}
case_internal_death() {   # death after a confirmed delete: the EXIT trap carries the archived id
  local d="$ROOT/death"
  scratch "$d"
  sed -i 's/^    DELETED_IDS+=(.*)$/&; false/' "$d/inngest-archive-stale-apps.sh"
  canon
  TARGET="$d/inngest-archive-stale-apps.sh" run_hook apply "$HOOK" "$U"
  expect_fail FAILED internal
  assert_contains "rc/line + archived + restore_ids for the first id" "$OUT" " archived=$S10_ID@$U_S10 restore_ids=$S10_ID"
  assert_contains "rc carried" "$OUT" " rc=1 line="
  assert_contains "marker carries the archived id" "$LOGS" "archived=$S10_ID "
}

BEHAVIOUR_CASES=(
  case_dry_canonical case_dry_nothing case_apply_canonical case_apply_only_localhost case_apply_nothing
  case_apply_nothing_public_error
  case_g1_public_missing case_g1_owns_functions case_g1_not_placeholder case_g1_gql_errors case_g1_unexpected_app
  case_g1_bad_mode_unset case_g1_bad_mode_upper case_g1_bad_mode_trailing_space case_g1_bad_mode_dryrun
  case_g1_not_stale_null case_g1_not_stale_empty case_g1_public_row_error case_g1_public_row_empty_count
  case_g1_public_row_empty_functions case_g1_read_timeout case_g1_uppercase_id case_g1_injected_count
  case_g1_apps_not_array case_g1_hook_missing case_g1_hook_other case_g1_body_empty_object case_g1_body_capture_mode
  case_duplicate_url case_duplicate_public case_h_every_read_before case_h_reverse_order
  case_g3_stub_rejects case_g3_static_and_apply case_g3_repo_static case_g3_comment_harness
  case_g4_stale_remaining case_g4_functions_changed case_g4_public_functions_changed case_g4_postcheck_unreadable
  case_g4_partial_timeout case_g4_public_error_refreshed case_partial_errors_envelope case_partial_unreadable
  case_partial_first_delete_fails
  case_restore_both case_restore_id_mismatch case_restore_public_id case_restore_already_active
  case_restore_bad_ids_malformed case_restore_bad_ids_empty case_restore_bad_ids_unset case_restore_bad_ids_duplicate
  case_restore_bad_ids_three case_restore_bad_ids_newline case_restore_bad_ids_upper case_restore_bad_ids_trailing_comma
  case_restore_unresolved case_restore_failed_missing case_restore_public_errored_proceeds case_restore_create_timeout
  case_restore_url_case case_restore_url_slash case_restore_not_placeholder case_restore_owns_functions
  case_restore_duplicate_url case_restore_unexpected_app
  case_ids_unexpected_dry case_ids_unexpected_apply case_dependency_missing case_internal_death
)

echo "=== inngest-archive-stale-apps.sh behaviour cases ==="
if [ ! -f "$SHIPPED" ]; then echo "  FAIL: $SHIPPED does not exist"; FAIL=$((FAIL + 1)); fi
for c in "${BEHAVIOUR_CASES[@]}"; do run_case "$c"; done

# --- reason tokens: closed list == script's REASONS == runbook table == observed in this run (AC1) ---
CASES=$((CASES + 1))
echo "CASE: reason-token coverage"
assert_eq "script REASONS equals the suite's literal list" "$ALL_REASONS" "$(sed -nE 's/^readonly REASONS="(.*)"$/\1/p' "$SHIPPED")"
# The table rows of THIS op's runbook section only (another section's table can name the same token), read
# into a variable first: `grep … | grep -q` under pipefail SIGPIPEs the writer on an early match and reads FALSE.
RUNBOOK_TABLE="$(awk '/^## Stale app rows: `op=archive-stale-apps`/{s=1;next} s&&/^## /{exit} s&&/^\|/' "$RUNBOOK" 2>/dev/null)"
assert_eq "the runbook's archive section has a reason table" "1" "$([ -n "$RUNBOOK_TABLE" ] && echo 1 || echo 0)"
for t in $ALL_REASONS; do
  assert_eq "reason $t is observed in a case" "1" "$(grep -qx "$t" "$OBSERVED" && echo 1 || echo 0)"
  assert_eq "reason $t is in the runbook reason table" "1" "$(printf '%s\n' "$RUNBOOK_TABLE" | grep -F "\`$t\`" >/dev/null && echo 1 || echo 0)"
done
assert_eq "no observed reason outside the closed list" "" "$(sort -u "$OBSERVED" | grep -vxF -f <(tr ' ' '\n' <<<"$ALL_REASONS") || true)"

# ============================================================================================================
# Source mutants: each applied with sed to a scratch copy; its target case must go RED.
# ============================================================================================================
run_mutant() {   # <name> <target-case> <sed-script>
  local name="$1" tcase="$2" sedscript="$3" dir
  MUTANTS=$((MUTANTS + 1))
  dir="$ROOT/mutant-$MUTANTS"
  scratch "$dir"
  printf '%s\n' "$sedscript" > "$ROOT/mutant-$MUTANTS.sed"
  sed -i -f "$ROOT/mutant-$MUTANTS.sed" "$dir/inngest-archive-stale-apps.sh"
  echo "MUTANT $MUTANTS: $name -> $tcase"
  if cmp -s "$SHIPPED" "$dir/inngest-archive-stale-apps.sh"; then
    echo "  FAIL: mutant '$name' did not change the script (sed anchor drifted)"; FAIL=$((FAIL + 1)); return 0
  fi
  local p=$PASS f=$FAIL c=$CASES
  MUTANT_RUN=1 TARGET="$dir/inngest-archive-stale-apps.sh" run_case "$tcase" >/dev/null 2>&1
  local killed=$((FAIL - f))
  PASS=$p FAIL=$f CASES=$c
  if (( killed > 0 )); then echo "  PASS: mutant '$name' is RED ($killed failing assertion(s))"; PASS=$((PASS + 1));
  else echo "  FAIL: mutant '$name' SURVIVED: $tcase stayed green"; FAIL=$((FAIL + 1)); fi
}

echo "=== source mutants ==="
# shellcheck disable=SC2016
{
run_mutant "G1#7 refusal gate moved after the first deleteApp" case_g1_owns_functions '/^  _gate  # apply-gate$/d
s/^    DELETED_IDS+=(.*)$/&; _gate/'
run_mutant "G1#11 _gql returns curl exit code" case_g1_read_timeout 's/return 0  # _gql-always-zero/return "$GQL_RC"/'
run_mutant "G3#1 by-name mutation added to DELETE_M" case_g3_static_and_apply 's/{ deleteApp(id: \$id) }/{ deleteApp(id: $id) deleteAppByName(name: "") }/'
run_mutant "G3#2 by-name built by concatenation" case_g3_static_and_apply "s/{ deleteApp(id: \\\$id) }'\$/{ deleteApp'\"ByName\"'(name: \"\") }'/"
run_mutant "G3#3 one byte of READ_Q changed" case_dry_canonical 's/functions { id } }'"'"'$/functions { id  } }'"'"'/'
run_mutant "G4#5 postcheck re-read deleted" case_apply_canonical '/^  _read_state  # postcheck-read$/d'
run_mutant "G4#6 archived set from the counter" case_g4_partial_timeout 's/^      archived_json=.*# archived-from-reread$/      archived_json=$(_deleted_json)/'
run_mutant "G4#7 rollback ids on every postcheck failure" case_g4_functions_changed 's/"\${DELETED_IDS\[0\]+archived=\$(_csv_pairs)}" ;;$/"archived=$(_csv_pairs) restore_ids=$(_csv_ids)" ;;/'
run_mutant "owns_functions predicate dropped" case_g1_owns_functions '/any(\$s\[\]; \.functionCount != 0) then "owns_functions"$/d'
run_mutant "unexpected_app predicate dropped" case_g1_unexpected_app 's/if any(\$r\[\]; \.c == "other") then "unexpected_app"/if false then "unexpected_app"/'
run_mutant "mode default arm selects apply" case_g1_bad_mode_upper 's/^  \*) OUT_MODE="invalid" ;;$/  *) OUT_MODE="apply" ;;/'
run_mutant "public_row_error predicate dropped" case_g1_public_row_error '/then "public_row_error"$/d'
run_mutant "hook field no longer checked" case_g1_hook_missing 's/ || \[ "\${INNGEST_ARCHIVE_HOOK:-}" != "\$ARCHIVE_TAG" \]//'
run_mutant "postcheck public functionCount compare dropped" case_g4_public_functions_changed 's/or \$a\[0\]\.functionCount != \$before\.public\.function_count //'
run_mutant "restore id byte-set check dropped" case_restore_bad_ids_newline 's/|\*\[!0-9a-f,-\]\*) _refuse bad_ids/) _refuse bad_ids/'
run_mutant "restore_ids_unexpected check dropped" case_ids_unexpected_apply 's/then _refuse restore_ids_unexpected; fi/then :; fi/'
run_mutant "not_stale predicate dropped" case_g1_not_stale_null '/then "not_stale"$/d'
run_mutant "restore resolve verdict bypassed" case_restore_url_case '/^    case "\$kind" in$/i\    kind=ok:0'
}

echo ""
echo "=== Results: $PASS passed, $FAIL failed; $CASES behaviour case(s), $MUTANTS mutant(s) ==="
# Floors (exact), reported via printf + exit, never through the assertion helpers.
EXPECTED_CASES=72
EXPECTED_MUTANTS=18
if (( CASES != EXPECTED_CASES )); then
  printf 'CASE FLOOR: executed %d behaviour case(s), expected exactly %d\n' "$CASES" "$EXPECTED_CASES" >&2
  exit 1
fi
if (( MUTANTS != EXPECTED_MUTANTS )); then
  printf 'MUTANT FLOOR: executed %d mutant(s), expected exactly %d\n' "$MUTANTS" "$EXPECTED_MUTANTS" >&2
  exit 1
fi
if (( PASS == 0 )); then printf 'VACUOUS: zero assertions passed\n' >&2; exit 1; fi
[[ "$FAIL" -gt 0 ]] && exit 1 || exit 0
