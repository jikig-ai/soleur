#!/usr/bin/env bash
# Behavioural suite for inngest-archive-stale-apps.sh (#12742; plan
# knowledge-base/project/plans/archive/20261202-231638-2026-12-02-feat-inngest-archive-stale-apps-op-plan.md, Guard Contract
# Guards 1, 3 and 4, Test Scenarios "Hook suite").
#
# Schema pinned: inngest v1.53.0 (apps read and deleteApp re-verified)
#
# SEAM. A `curl` stub on PATH is the transport boundary (never an env fixture above the guard code). It:
#   * compares the request's `.query` BYTE-FOR-BYTE with the two query literals written in THIS file
#     (Q_READ / Q_DELETE below, never read from the script) and rejects anything
#     else, and any body containing "ByName", by logging `forbidden_op` (every case asserts zero);
#   * rejects a target URL other than the private-net default the sourced registry probe resolves;
#   * appends `<operation> <variables>` to calls.log AT CALL TIME, so order and counts are observable, and
#     the full argv (the body replaced by <body>) to argv.log, so the transport flags are observable;
#   * answers from per-case fixture files: <op>.<n>.json (n-th call of that op), <op>.json, else the
#     operation's captured default; <op>.<n>.rc makes the n-th
#     call exit with that code after logging it (curl exit 28 = timeout).
# A `logger` stub records `<tag><TAB><message>` so the one-marker-per-run contract is checked on every case.
# The link env file is a per-case seam too (INNGEST_LINK_ENV_FILE, absent by default): the sourced registry
# probe resolves it, so the invalid and https states are driven through the real resolver.
#
# FIXTURE PROVENANCE. Response shapes were captured on 2026-12-02 from the pinned image
# inngest/inngest:v1.45.1 run LOCALLY, then replayed on inngest/inngest:v1.53.0 the same day with identical
# responses (`inngest start`, SQLite, two unreachable --sdk-url values; no
# production endpoint was contacted). Captured bodies, ids replaced by the synthesized ids below:
#   apps read     {"data":{"apps":[{"id":"…","name":"","url":"http://localhost:3000/api/inngest","error":"unreachable","functionCount":0}],"functions":[]}}
#   deleteApp     {"data":{"deleteApp":"<the id sent>"}}
#   validation errors envelope   {"errors":[{"message":"Cannot query field …","extensions":{"code":"GRAPHQL_VALIDATION_FAILED"}}],"data":null}
# The public row's healthy shape (error null, functionCount > 0) was not captured (that needs a reachable
# SDK); it follows the same App type.
# The op is forward-only (CTO ruling Q1, 2026-12-02): mode=restore, its operations and its cases were removed;
# `restore` is now one more bad_mode input.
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

# ---- the two allowlisted operations, written literally (Guard 3) -------------------------------------------
# shellcheck disable=SC2016
Q_READ='query ArchiveStaleAppsRead { apps { id name url error functionCount } functions { id } }'
# shellcheck disable=SC2016
Q_DELETE='mutation ArchiveStaleApp($id: String!) { deleteApp(id: $id) }'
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

ALL_REASONS="bad_mode link_env_invalid dependency_missing read_failed gql_errors malformed duplicate_id unexpected_app public_missing duplicate_public duplicate_url public_row_error public_row_empty not_placeholder owns_functions not_stale delete_failed stale_remaining postcheck_unexpected_rows public_row_changed functions_changed public_functions_changed postcheck_unreadable internal"

# ---- stubs -------------------------------------------------------------------------------------------------
BIN="$ROOT/bin"
mkdir -p "$BIN"
cat > "$BIN/curl" <<'STUB'
#!/usr/bin/env bash
d="${STUB_DIR:?}"
body="" prev="" last=""
argv=()
for a in "$@"; do
  if [ "$prev" = "--data-binary" ]; then body="$a"; argv+=("<body>"); else argv+=("$a"); fi
  prev="$a"; last="$a"
done
printf '%s\n' "${argv[*]}" >> "$d/argv.log"
qj=$(printf '%s' "$body" | jq -c '.query' 2>/dev/null)
op=""
if [ "$qj" = "$(jq -nc --arg q "$STUB_Q_READ" '$q')" ]; then op=ArchiveStaleAppsRead
elif [ "$qj" = "$(jq -nc --arg q "$STUB_Q_DELETE" '$q')" ]; then op=ArchiveStaleApp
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
elif [ -f "$d/$op.json" ]; then cat "$d/$op.json"
else
  case "$op" in
    ArchiveStaleApp) jq -nc --arg id "$vid" '{data: {deleteApp: $id}}' ;;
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
run_hook() {   # <mode|@unset> <hook|@unset>
  local target="${TARGET:-$SHIPPED}"
  assert_fixture_dir "$CASE_DIR"
  : > "$CASE_DIR/calls.log"; : > "$CASE_DIR/logger.log"; : > "$CASE_DIR/argv.log"
  local -a e=("PATH=$BIN:$PATH" "HOME=$CASE_DIR" "STUB_DIR=$CASE_DIR" "STUB_GQL_URL=${STUB_URL:-$GQL_DEFAULT}"
              "STUB_Q_READ=$Q_READ" "STUB_Q_DELETE=$Q_DELETE"
              "INNGEST_LINK_ENV_FILE=${LINK_ENV:-$CASE_DIR/absent-link.env}")
  [ "$1" != "$U" ] && e+=("INNGEST_ARCHIVE_MODE=$1")
  [ "$2" != "$U" ] && e+=("INNGEST_ARCHIVE_HOOK=$2")
  RC=0
  OUT=$(env -i "${e[@]}" bash "$target" 2>"$CASE_DIR/stderr.txt") || RC=$?
  ERR=$(cat "$CASE_DIR/stderr.txt")
  LOGS=$(cat "$CASE_DIR/logger.log")
  CALLS_N=$(grep -c . "$CASE_DIR/calls.log" || true)
  MUT_N=$(grep -c '^ArchiveStaleApp ' "$CASE_DIR/calls.log" || true)
  DEL_N="$MUT_N"
  READS_N=$(grep -c '^ArchiveStaleAppsRead ' "$CASE_DIR/calls.log" || true)
  FORB_N=$(grep -c '^forbidden_op' "$CASE_DIR/calls.log" || true)
  if [ "$MUTANT_RUN" = 0 ]; then grep -oE ' reason=[a-z_]+' <<<"$OUT" | sed 's/^ reason=//' >> "$OBSERVED"; fi
  contract
}
HOOK="inngest-archive-stale-apps"
MARKER_RE='^inngest-archive-stale-apps	SOLEUR_INNGEST_ARCHIVE_STALE_APPS mode=[a-z-]+ outcome=[a-z_]+ reason=[a-z_]+ selected=[0-9]+ archived=([0-9a-f,-]+|none) fns_before=([0-9]+|na) fns_after=([0-9]+|na) public_fns=([0-9]+|na)( rc=[0-9]+ line=[0-9]+)?$'
LINE_RE='^inngest-archive-stale-apps: (REFUSED|PARTIAL|POSTCHECK_FAILED|FAILED) mode=[a-z-]+ reason=[a-z_]+( postcheck=[a-z_]+)?( rc=[0-9]+ line=[0-9]+)?( archived=[^ ]+)?$'
contract() {   # asserted on EVERY run (AC5, AC6, Guard 3)
  local probe_lines="${PROBE_LOG_LINES:-0}"
  assert_eq "stderr is empty" "" "$ERR"
  assert_eq "zero forbidden_op calls" "0" "$FORB_N"
  # One line under this hook's tag, and it is the marker. The only other line allowed is the sourced registry
  # probe's own LINK_ENV_INVALID row, and only where the case declares it (PROBE_LOG_LINES=1).
  assert_eq "exactly one logger line under the archive tag, and it is the marker (other lines: $probe_lines link-env row)" \
    "$((1 + probe_lines)):1:1:$probe_lines" \
    "$(grep -c . "$CASE_DIR/logger.log" || true):$(grep -c '^inngest-archive-stale-apps	' "$CASE_DIR/logger.log" || true):$(grep -cE "$MARKER_RE" "$CASE_DIR/logger.log" || true):$(grep -c '^inngest-registry-probe	SOLEUR_INNGEST_LINK_ENV_INVALID ' "$CASE_DIR/logger.log" || true)"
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
  if [ "$1 $2" = "FAILED internal" ]; then   # the ERR_LINE diagnostic is live: a positive rc AND a positive line
    assert_eq "stdout rc=/line= are positive integers" "1" "$(grep -cE ' rc=[1-9][0-9]* line=[1-9][0-9]*( |$)' <<<"$OUT" || true)"
    assert_eq "marker rc=/line= are positive integers" "1" "$(grep -cE ' rc=[1-9][0-9]* line=[1-9][0-9]*$' <<<"$LOGS" || true)"
  fi
}
no_mutation() { assert_eq "ZERO mutation calls" "0" "$MUT_N"; }
no_curl() { assert_eq "ZERO curl calls of any kind" "0" "$CALLS_N"; }

# ---- scratch copies ----------------------------------------------------------------------------------------
scratch() {   # <dir> [with-probe=1]: copy the script (and the probe) into a fresh dir; prints the script path
  local dir="$1"
  assert_fixture_dir "$dir"
  rm -rf -- "$dir"; mkdir -p "$dir"
  cp "${TARGET:-$SHIPPED}" "$dir/inngest-archive-stale-apps.sh"   # under a mutant run, the mutant is the base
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
  run_hook dry-run "$HOOK"
  expect_ok would_archive
  no_mutation
  assert_eq "one read" "1" "$READS_N"
  assert_eq "selected = both stale rows, constant order" "$S10_ID@$U_S10,$SLH_ID@$U_SLH" "$(jq -r '[.selected[] | "\(.id)@\(.url)"] | join(",")' <<<"$OUT")"
  assert_eq "public + functions_total" "$PUB_ID 3 3" "$(jq -r '"\(.public.id) \(.public.function_count) \(.functions_total)"' <<<"$OUT")"
  assert_contains "marker counts" "$LOGS" "mode=dry-run outcome=would_archive reason=none selected=2 archived=none fns_before=3 fns_after=na public_fns=3"
}
case_dry_nothing() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW")"
  run_hook dry-run "$HOOK"
  expect_ok nothing_to_archive
  no_mutation
  assert_eq "selected empty" "0" "$(jq -r '.selected | length' <<<"$OUT")"
}
case_apply_canonical() {
  canon
  run_hook apply "$HOOK"
  expect_ok archived
  assert_eq "two deleteApp calls, by id, in order" "ArchiveStaleApp {\"id\":\"$S10_ID\"}|ArchiveStaleApp {\"id\":\"$SLH_ID\"}" \
    "$(grep '^ArchiveStaleApp ' "$CASE_DIR/calls.log" | paste -sd'|')"
  assert_eq "two reads (Guard 4 row 5)" "2" "$READS_N"
  assert_eq "call order read,del,del,read" "ArchiveStaleAppsRead ArchiveStaleApp ArchiveStaleApp ArchiveStaleAppsRead" "$(cut -d' ' -f1 "$CASE_DIR/calls.log" | paste -sd' ')"
  assert_eq "archived lists both" "$S10_ID@$U_S10,$SLH_ID@$U_SLH" "$(jq -r '[.archived[] | "\(.id)@\(.url)"] | join(",")' <<<"$OUT")"
  assert_eq "function totals before/after" "3 3" "$(jq -r '"\(.functions_total_before) \(.functions_total_after)"' <<<"$OUT")"
  assert_contains "marker" "$LOGS" "mode=apply outcome=archived reason=none selected=2 archived=$S10_ID,$SLH_ID fns_before=3 fns_after=3 public_fns=3"
}
case_apply_only_localhost() {   # also harness row (c)
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$SLH_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(read_body "$PUB_ROW")"
  run_hook apply "$HOOK"
  expect_ok archived
  assert_eq "one deleteApp, the localhost id" "ArchiveStaleApp {\"id\":\"$SLH_ID\"}" "$(grep '^ArchiveStaleApp ' "$CASE_DIR/calls.log")"
}
case_apply_nothing() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW")"
  run_hook apply "$HOOK"
  expect_ok nothing_to_archive
  no_mutation
  assert_eq "archived empty" "0" "$(jq -r '.archived | length' <<<"$OUT")"
}
case_apply_nothing_public_error() {
  fx ArchiveStaleAppsRead.json "$(read_body "$(row "$PUB_ID" soleur "$U_PUB" '"unreachable"' 3)")"
  run_hook apply "$HOOK"
  expect_fail REFUSED public_row_error
  no_mutation
}
# --- Guard 1 ---
case_g1_public_missing() {
  fx ArchiveStaleAppsRead.json "$(read_body "$S10_ROW" "$SLH_ROW")"
  run_hook apply "$HOOK"; expect_fail REFUSED public_missing; no_mutation
}
case_g1_owns_functions() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$(row "$S10_ID" "" "$U_S10" '"unreachable"' 1)" "$SLH_ROW")"
  run_hook apply "$HOOK"; expect_fail REFUSED owns_functions; no_mutation
}
case_g1_not_placeholder() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$S10_ROW" "$(row "$SLH_ID" soleur "$U_SLH" '"unreachable"' 0)")"
  run_hook apply "$HOOK"; expect_fail REFUSED not_placeholder
  assert_eq "ZERO mutation calls (the compliant first row is NOT archived)" "0" "$MUT_N"
}
case_g1_gql_errors() {
  fx ArchiveStaleAppsRead.json "$(jq -c --argjson d "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")" '. + {data: $d.data}' <<<"$ERRORS_BODY")"
  run_hook apply "$HOOK"; expect_fail REFUSED gql_errors; no_mutation
  assert_absent "GraphQL message absent from stdout" "$OUT" "password"
  assert_absent "GraphQL message absent from the marker" "$LOGS" "password"
  assert_absent "DSN absent from stdout+marker" "$OUT $LOGS" "postgres://"
}
case_g1_unexpected_app() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW" "$(row "$OTH_ID" "" "http://10.0.1.11:3000/api/inngest" '"unreachable"' 0)")"
  run_hook apply "$HOOK"; expect_fail REFUSED unexpected_app; no_mutation
}
_bad_mode() { canon; run_hook "$1" "$HOOK"; expect_fail REFUSED bad_mode; no_curl; assert_contains "raw mode never echoed" "$OUT" " mode=invalid "; }
case_g1_bad_mode_unset() { _bad_mode "$U"; }
case_g1_bad_mode_upper() { _bad_mode APPLY; }
case_g1_bad_mode_trailing_space() { _bad_mode "apply "; }
case_g1_bad_mode_dryrun() { _bad_mode dryrun; }
case_g1_bad_mode_restore() { _bad_mode restore; }   # Q1: the op is forward-only; the old restore mode is just a bad mode
case_g1_not_stale_null() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$(row "$S10_ID" "" "$U_S10" null 0)" "$SLH_ROW")"
  run_hook apply "$HOOK"; expect_fail REFUSED not_stale; no_mutation
}
case_g1_not_stale_empty() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$S10_ROW" "$(row "$SLH_ID" "" "$U_SLH" '""' 0)")"
  run_hook apply "$HOOK"; expect_fail REFUSED not_stale; no_mutation
}
case_g1_public_row_error() {
  fx ArchiveStaleAppsRead.json "$(read_body "$(row "$PUB_ID" soleur "$U_PUB" '"unreachable"' 3)" "$S10_ROW" "$SLH_ROW")"
  run_hook apply "$HOOK"; expect_fail REFUSED public_row_error; no_mutation
}
case_g1_public_row_empty_count() {
  fx ArchiveStaleAppsRead.json "$(read_body "$(row "$PUB_ID" soleur "$U_PUB" null 0)" "$S10_ROW" "$SLH_ROW")"
  run_hook apply "$HOOK"; expect_fail REFUSED public_row_empty; no_mutation
}
case_g1_public_row_empty_functions() {
  fx ArchiveStaleAppsRead.json "$(FNS=0 read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  run_hook apply "$HOOK"; expect_fail REFUSED public_row_empty; no_mutation
}
case_g1_read_timeout() {
  canon; fx ArchiveStaleAppsRead.1.rc 28
  run_hook apply "$HOOK"; expect_fail REFUSED read_failed; no_mutation
}
case_g1_uppercase_id() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$(row "5B0C6F3E-0000-4000-8000-0000000000A0" "" "$U_S10" '"unreachable"' 0)" "$SLH_ROW")"
  run_hook apply "$HOOK"; expect_fail REFUSED malformed; no_mutation
}
case_g1_injected_count() {
  local inj
  inj=$(jq -nc --arg v "a[\$(touch $CASE_DIR/pwned)]" '$v')
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$(row "$S10_ID" "" "$U_S10" '"unreachable"' "$inj")" "$SLH_ROW")"
  run_hook apply "$HOOK"; expect_fail REFUSED malformed; no_mutation
  assert_eq "server-supplied expression was never evaluated" "absent" "$([ -e "$CASE_DIR/pwned" ] && echo present || echo absent)"
}
case_g1_apps_not_array() {
  fx ArchiveStaleAppsRead.json '{"data":{"apps":{},"functions":[]}}'
  run_hook dry-run "$HOOK"; expect_fail REFUSED malformed; no_mutation
}
case_g1_hook_missing() { canon; run_hook apply "$U"; expect_fail REFUSED bad_mode; no_curl; }
case_g1_hook_other() { canon; run_hook apply inngest-rearm-reminders; expect_fail REFUSED bad_mode; no_curl; }
case_g1_body_empty_object() { canon; run_hook "$U" "$U"; expect_fail REFUSED bad_mode; no_curl; }
case_g1_body_capture_mode() { canon; run_hook capture "$U"; expect_fail REFUSED bad_mode; no_curl; }
case_duplicate_url() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$S10_ROW" "$(row "$ALT_ID" "" "$U_S10" '"unreachable"' 0)" "$SLH_ROW")"
  run_hook apply "$HOOK"; expect_fail REFUSED duplicate_url; no_mutation
}
case_duplicate_public() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$(row "$ALT_ID" soleur "$U_PUB" null 3)" "$S10_ROW")"
  run_hook dry-run "$HOOK"; expect_fail REFUSED duplicate_public; no_mutation
}
case_h_every_read_before() {   # harness (a): the postcheck must really read the second response
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  run_hook apply "$HOOK"; expect_fail POSTCHECK_FAILED stale_remaining
  assert_eq "two deletes happened" "2" "$DEL_N"
}
case_h_reverse_order() {   # harness (b): public last, different function ids at the same count
  fx ArchiveStaleAppsRead.1.json "$(read_body "$SLH_ROW" "$S10_ROW" "$PUB_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(FN_PREFIX=other read_body "$PUB_ROW")"
  run_hook apply "$HOOK"; expect_ok archived
  assert_eq "delete order is the fixed STALE_URLS order, not server order" "ArchiveStaleApp {\"id\":\"$S10_ID\"}|ArchiveStaleApp {\"id\":\"$SLH_ID\"}" \
    "$(grep '^ArchiveStaleApp ' "$CASE_DIR/calls.log" | paste -sd'|')"
  assert_eq "archived lists both, in the fixed order" "$S10_ID@$U_S10,$SLH_ID@$U_SLH" "$(jq -r '[.archived[] | "\(.id)@\(.url)"] | join(",")' <<<"$OUT")"
}
# --- Guard 3 ---
case_g3_stub_rejects() {   # instrument self-test: the stub must reject what the hook must never send
  local e=("STUB_DIR=$CASE_DIR" "STUB_GQL_URL=$GQL_DEFAULT" "STUB_Q_READ=$Q_READ" "STUB_Q_DELETE=$Q_DELETE")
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
  assert_eq "exactly one named mutation (AC3)" "'mutation ArchiveStaleApp " \
    "$(grep -oE "'mutation [A-Za-z]+" "$t" | sort -u | tr '\n' ' ')"
  assert_eq "grep -c \"'mutation \" is 1" "1" "$(grep -c "'mutation " "$t")"
  canon
  run_hook apply "$HOOK"; expect_ok archived
}
# Guard 3 static backstop for the whole tree (moved here from cutover-inngest-workflow.test.sh, simplicity AC3): every
# file git grep sees, tracked and untracked (not ignored), minus knowledge-base/ (the prohibition text) and THIS suite,
# comments INCLUDED, must not name the forbidden mutation. That is the plan's AC3 command verbatim, plus --untracked.
case_g3_repo_static() {
  assert_eq "shipped script never names the joined by-name token, comments included (AC3)" "0" "$(grep -c 'deleteAppByName' "$SHIPPED" || true)"
  local hits kb
  hits=$(git -C "$REPO_ROOT" grep -lI --untracked -F deleteAppByName -- ':!knowledge-base' ':!*inngest-archive-stale-apps.test.sh' 2>/dev/null || true)
  assert_eq "git grep finds no by-name delete outside knowledge-base/ and this suite (AC3)" "" "$hits"
  kb=$(git -C "$REPO_ROOT" grep -lI --untracked -F deleteAppByName -- knowledge-base 2>/dev/null | head -1 || true)
  assert_eq "non-vacuity: the same git grep reaches the tree (it finds the prohibition text under knowledge-base/)" "1" "$([ -n "$kb" ] && echo 1 || echo 0)"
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
  run_hook apply "$HOOK"; expect_fail POSTCHECK_FAILED stale_remaining
  assert_contains "archived printed" "$OUT" " archived=$S10_ID@$U_S10,$SLH_ID@$U_SLH"
}
case_g4_functions_changed() {
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(FNS=2 read_body "$PUB_ROW")"
  run_hook apply "$HOOK"; expect_fail POSTCHECK_FAILED functions_changed
  assert_contains "archived printed on a postcheck failure" "$OUT" " archived=$S10_ID@$U_S10,$SLH_ID@$U_SLH"
  assert_contains "marker fns_after" "$LOGS" "fns_before=3 fns_after=2 "
}
case_g4_public_functions_changed() {
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(read_body "$(row "$PUB_ID" soleur "$U_PUB" null 4)")"
  run_hook apply "$HOOK"; expect_fail POSTCHECK_FAILED public_functions_changed
  assert_contains "archived printed on a postcheck failure" "$OUT" " archived=$S10_ID@$U_S10,$SLH_ID@$U_SLH"
}
case_g4_postcheck_unreadable() {
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleAppsRead.2.json "$ERRORS_BODY"
  run_hook apply "$HOOK"; expect_fail POSTCHECK_FAILED postcheck_unreadable
  assert_contains "archived printed on a postcheck failure" "$OUT" " archived=$S10_ID@$U_S10,$SLH_ID@$U_SLH"
  assert_absent "no GraphQL text" "$OUT $LOGS" "password"
}
case_g4_partial_timeout() {   # second delete times out AFTER the server wrote; the re-read decides
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(read_body "$PUB_ROW")"
  fx ArchiveStaleApp.2.rc 28
  run_hook apply "$HOOK"; expect_fail PARTIAL delete_failed
  assert_contains "BOTH ids archived (from the re-read, not the confirmed-delete list)" "$OUT" " postcheck=none archived=$S10_ID@$U_S10,$SLH_ID@$U_SLH"
  assert_contains "marker fns_after from the re-read" "$LOGS" "fns_before=3 fns_after=3 "
}
case_partial_functions_moved() {   # a stopped apply still runs the function-count comparison on its re-read
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(FNS=2 read_body "$PUB_ROW" "$SLH_ROW")"
  fx ArchiveStaleApp.2.rc 28
  run_hook apply "$HOOK"; expect_fail PARTIAL delete_failed
  assert_contains "postcheck token, then the archived row" "$OUT" " postcheck=functions_changed archived=$S10_ID@$U_S10"
  assert_contains "marker fns_after" "$LOGS" "archived=$S10_ID fns_before=3 fns_after=2 "
}
case_g4_public_error_refreshed() {   # harness: must PASS
  fx ArchiveStaleAppsRead.1.json "$(read_body "$(row "$PUB_ID" soleur "$U_PUB" '""' 3)" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(read_body "$PUB_ROW")"
  run_hook apply "$HOOK"; expect_ok archived
}
case_partial_errors_envelope() {
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleAppsRead.2.json "$(read_body "$PUB_ROW" "$SLH_ROW")"
  fx ArchiveStaleApp.2.json '{"errors":[{"message":"invalid UUID length: 10","path":["deleteApp"]}],"data":null}'
  run_hook apply "$HOOK"; expect_fail PARTIAL delete_failed
  assert_contains "first id only" "$OUT" " archived=$S10_ID@$U_S10"
  assert_absent "the second id is not listed" "$OUT" "$SLH_ID"
  assert_absent "GraphQL message absent" "$OUT $LOGS" "UUID length"
}
case_partial_unreadable() {
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleApp.2.rc 28
  fx ArchiveStaleAppsRead.2.rc 28
  run_hook apply "$HOOK"; expect_fail PARTIAL delete_failed
  assert_contains "only the confirmed delete is listed (the failed row's state is unknown; the dry-run shows it)" "$OUT" " archived=$S10_ID@$U_S10"
  assert_absent "the unconfirmed id is not listed as archived" "$OUT" "$SLH_ID"
  assert_contains "the failed re-read is named, then the confirmed delete" "$OUT" " postcheck=postcheck_unreadable archived=$S10_ID@$U_S10"
}
case_first_delete_lost_unreadable() {   # review round 2 (P3-2): first delete's answer lost AND the re-read fails
  fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleApp.1.rc 28
  fx ArchiveStaleAppsRead.2.rc 28
  run_hook apply "$HOOK"; expect_fail FAILED delete_failed
  assert_eq "stopped at the first (lost) delete" "1" "$DEL_N"
  assert_contains "the line says the re-read failed: the row's state is unknown, not 'nothing archived'" "$OUT" " reason=delete_failed postcheck=postcheck_unreadable"
  assert_absent "no confirmed delete, so no archived= token" "$OUT" "archived="
}
case_partial_first_delete_fails() {
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleApp.1.json '{"errors":[{"message":"boom"}],"data":null}'
  run_hook apply "$HOOK"; expect_fail FAILED delete_failed
  assert_eq "stopped at the first failure" "1" "$DEL_N"
  assert_contains "the re-read comparison is still reported" "$OUT" " postcheck=none"
  assert_absent "nothing archived: no archived= token, so not PARTIAL" "$OUT" "archived="
}
case_delete_answers_other_id() {   # a deleteApp answering another id is NOT a confirmed delete
  fx ArchiveStaleAppsRead.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"
  fx ArchiveStaleApp.1.json "{\"data\":{\"deleteApp\":\"$ALT_ID\"}}"
  run_hook apply "$HOOK"; expect_fail FAILED delete_failed
  assert_eq "stopped at the unconfirmed delete" "1" "$DEL_N"
  assert_absent "the unconfirmed id is not reported archived" "$OUT" "archived="
}
case_dependency_missing() {
  local d="$ROOT/nodep"
  scratch "$d" 0
  canon
  TARGET="$d/inngest-archive-stale-apps.sh" run_hook apply "$HOOK"
  expect_fail REFUSED dependency_missing; no_curl
}
case_internal_death() {   # death right after the FIRST confirmed delete: the EXIT trap carries that row
  local d="$ROOT/death"
  scratch "$d"
  sed -i 's/^    DELETED_PAIRS=.*$/&; false/' "$d/inngest-archive-stale-apps.sh"
  assert_eq "harness: the death was injected once" "1" "$(grep -c '; false$' "$d/inngest-archive-stale-apps.sh")"
  local dl
  dl=$(grep -n '; false$' "$d/inngest-archive-stale-apps.sh" | cut -d: -f1)
  canon
  TARGET="$d/inngest-archive-stale-apps.sh" run_hook apply "$HOOK"
  expect_fail FAILED internal
  assert_contains "rc/line + archived for the first id" "$OUT" " rc=1 line=$dl "
  assert_contains "archived carries the first row" "$OUT" " archived=$S10_ID@$U_S10"
  assert_absent "the row never sent is not listed" "$OUT" "$SLH_ID"
  assert_contains "marker carries the archived id and rc/line" "$LOGS" "archived=$S10_ID fns_before=3 fns_after=na public_fns=3 rc=1 line=$dl"
}
case_internal_death_jq_gone() {   # jq fails after the first confirmed delete: the trap must still report it (no jq there)
  local d="$ROOT/death-nojq"
  scratch "$d"
  assert_eq "the EXIT backstop calls no jq" "0" \
    "$(awk '/^_on_exit\(\) \{$/{f=1} f{print} f && /^}$/{exit}' "$d/inngest-archive-stale-apps.sh" | grep -cw jq || true)"
  sed -i 's/^    DELETED_PAIRS=.*$/&; jq() { return 1; }/' "$d/inngest-archive-stale-apps.sh"
  assert_eq "harness: jq was shadowed once" "1" "$(grep -c 'jq() { return 1; }' "$d/inngest-archive-stale-apps.sh")"
  canon
  TARGET="$d/inngest-archive-stale-apps.sh" run_hook apply "$HOOK"
  expect_fail FAILED internal
  assert_contains "archived carries the first row" "$OUT" " archived=$S10_ID@$U_S10"
  assert_contains "marker carries the archived id" "$LOGS" "archived=$S10_ID "
}
case_internal_death_json_build() {   # the success-path JSON build fails after both deletes: both rows still reported
  local d="$ROOT/death-json"
  scratch "$d"
  # shellcheck disable=SC2016  # sed anchors on the literal $( and $DELETED_PAIRS, not expansions
  sed -i 's/\$(_pairs_json "\$DELETED_PAIRS")  # success-json$/$(false)/' "$d/inngest-archive-stale-apps.sh"
  # shellcheck disable=SC2016  # a grep anchor on the literal $(
  assert_eq "harness: the JSON build was replaced once" "1" "$(grep -c '^  archived_json=\$(false)$' "$d/inngest-archive-stale-apps.sh")"
  canon
  TARGET="$d/inngest-archive-stale-apps.sh" run_hook apply "$HOOK"
  expect_fail FAILED internal
  assert_contains "archived carries both rows" "$OUT" " archived=$S10_ID@$U_S10,$SLH_ID@$U_SLH"
  assert_contains "marker carries both ids" "$LOGS" "archived=$S10_ID,$SLH_ID "
}
# --- review round 1: duplicate ids, link env, transport bounds, postcheck shapes, vector tag ---
DUPID_READ() { read_body "$PUB_ROW" "$S10_ROW" "$(row "$PUB_ID" "" "$U_SLH" '"unreachable"' 0)"; }
case_duplicate_id() {
  fx ArchiveStaleAppsRead.json "$(DUPID_READ)"
  run_hook dry-run "$HOOK"; expect_fail REFUSED duplicate_id; no_mutation
}
case_duplicate_id_backstop() {   # must-PASS harness: with the classifier predicate disabled, _apply still refuses
  local d="$ROOT/dupid"
  scratch "$d"
  # shellcheck disable=SC2016  # a sed anchor on the jq variable $r, not a shell expansion
  sed -i 's/if (\$r | map(\.id) | unique | length) != (\$r | length) then "duplicate_id"/if false then "duplicate_id"/' "$d/inngest-archive-stale-apps.sh"
  assert_eq "harness: the classifier predicate was disabled" "1" "$(grep -c 'if false then "duplicate_id"' "$d/inngest-archive-stale-apps.sh")"
  fx ArchiveStaleAppsRead.json "$(DUPID_READ)"
  TARGET="$d/inngest-archive-stale-apps.sh" run_hook apply "$HOOK"
  expect_fail REFUSED duplicate_id; no_mutation
}
case_dup_backstop_jq_fails() {   # review round 2 (P3-6): a jq failure in the backstop is internal, never duplicate_id
  local d="$ROOT/dupjq"
  scratch "$d"
  # shellcheck disable=SC2016  # a sed anchor on the jq variable $p, not a shell expansion
  sed -i 's/any(\.selected\[\]; \.id == \$p)/error("injected")/' "$d/inngest-archive-stale-apps.sh"
  assert_eq "harness: the backstop's jq was broken once" "1" "$(grep -c 'error("injected")' "$d/inngest-archive-stale-apps.sh")"
  canon
  TARGET="$d/inngest-archive-stale-apps.sh" run_hook apply "$HOOK"
  expect_fail FAILED internal; no_mutation
  assert_absent "not reported as duplicate_id" "$OUT" "duplicate_id"
}
case_link_env_invalid() {   # the write path refuses the fallback endpoint; the probe's own row is the one extra line
  canon
  fx link.env 'INNGEST_LINK_URL=http://10.0.1.41:8288'
  LINK_ENV="$CASE_DIR/link.env" PROBE_LOG_LINES=1 run_hook apply "$HOOK"
  expect_fail REFUSED link_env_invalid; no_curl
}
case_link_env_https() {
  canon
  fx link.env "$(printf 'INNGEST_LINK_URL=https://10.0.1.40:8443\nINNGEST_LINK_SCHEME=https\nINNGEST_LINK_CACERT=/mnt/data/inngest-link/inngest-ca.pem')"
  LINK_ENV="$CASE_DIR/link.env" STUB_URL="https://10.0.1.40:8443/v0/gql" run_hook dry-run "$HOOK"
  expect_ok would_archive
  assert_eq "https argv: --disable first, the pinned --cacert, --noproxy, the https endpoint" "1" \
    "$(grep -cE '^--disable --noproxy \* .* --cacert /mnt/data/inngest-link/inngest-ca\.pem --noproxy \* .* https://10\.0\.1\.40:8443/v0/gql$' "$CASE_DIR/argv.log" || true)"
}
case_h_transport_bounds() {   # every GQL call is bounded, and the worst path fits the orchestrator's 60 s
  local t="${TARGET:-$SHIPPED}" a bad bound sites orch
  canon
  run_hook apply "$HOOK"; expect_ok archived
  a="$CASE_DIR/argv.log"
  assert_eq "every GQL call starts with --disable --noproxy '*' (4 calls)" "4:4" "$(grep -c . "$a" || true):$(grep -c '^--disable --noproxy \* ' "$a" || true)"
  bad=$(awk '{mt=""; ct=""; for (i = 1; i < NF; i++) { if ($i == "--max-time") mt = $(i + 1); if ($i == "--connect-timeout") ct = $(i + 1) }
             if (mt !~ /^[0-9]+$/ || mt + 0 > 10 || ct !~ /^[0-9]+$/) print NR}' "$a")
  assert_eq "every GQL call carries --max-time <= 10 and a numeric --connect-timeout" "" "$bad"
  sites=$(grep -cE '^[[:space:]]*_gql "\$[A-Z_]+" [^ ]+ [0-9]+$' "$t" || true)
  bound=$(grep -oE '^[[:space:]]*_gql "\$[A-Z_]+" [^ ]+ [0-9]+$' "$t" | awk '{print $NF}' | sort -n | tail -1)
  orch=$(awk '/^_archive_call\(\) \{$/{f=1} f{print} f && /^}$/{exit}' "$REPO_ROOT/scripts/cutover-inngest.sh" | grep -oE -- '--max-time [0-9]+' | awk '{print $2}' | tail -1)
  # Worst path: read + 2 deletes + re-read = 4 sequential calls; 20 s for webhook spawn and tunnel latency.
  assert_eq "4 x the _gql bound + 20 <= _archive_call's --max-time (sites=$sites bound=$bound orch=$orch)" "1" \
    "$([ "$sites" = 2 ] && [ -n "$bound" ] && [ -n "$orch" ] && [ $((4 * bound + 20)) -le "$orch" ] && echo 1 || echo 0)"
}
_after_pub_plus() { fx ArchiveStaleAppsRead.1.json "$(read_body "$PUB_ROW" "$S10_ROW" "$SLH_ROW")"; fx ArchiveStaleAppsRead.2.json "$(read_body "$@")"; }
case_g4_postcheck_extra_row() {
  _after_pub_plus "$PUB_ROW" "$(row "$OTH_ID" "" "http://10.0.1.11:3000/api/inngest" '"unreachable"' 0)"
  run_hook apply "$HOOK"; expect_fail POSTCHECK_FAILED postcheck_unexpected_rows
  assert_contains "archived printed" "$OUT" " archived=$S10_ID@$U_S10,$SLH_ID@$U_SLH"
}
case_g4_postcheck_duplicate_public() {
  _after_pub_plus "$PUB_ROW" "$(row "$ALT_ID" soleur "$U_PUB" null 3)"
  run_hook apply "$HOOK"; expect_fail POSTCHECK_FAILED postcheck_unexpected_rows
}
case_g4_public_row_recreated() {   # the public row came back under another id (an SDK re-sync after it was lost)
  _after_pub_plus "$(row "$ALT_ID" soleur "$U_PUB" null 3)"
  run_hook apply "$HOOK"; expect_fail POSTCHECK_FAILED public_row_changed
}
case_vector_tag() {   # the marker's tag is admitted by Source 4 and mirrored in both partition excludes
  local v="$SCRIPT_DIR/vector.toml" sec
  for sec in host_scripts_journald inngest_journald system_journald; do
    assert_eq "tag inngest-archive-stale-apps is in [sources.$sec]" "1" \
      "$(awk -v h="[sources.$sec]" '$0 == h {f = 1; next} f && /^\[/ {exit} f' "$v" | grep -cE '^[[:space:]]*"inngest-archive-stale-apps",' || true)"
  done
}

BEHAVIOUR_CASES=(
  case_dry_canonical case_dry_nothing case_apply_canonical case_apply_only_localhost case_apply_nothing
  case_apply_nothing_public_error
  case_g1_public_missing case_g1_owns_functions case_g1_not_placeholder case_g1_gql_errors case_g1_unexpected_app
  case_g1_bad_mode_unset case_g1_bad_mode_upper case_g1_bad_mode_trailing_space case_g1_bad_mode_dryrun case_g1_bad_mode_restore
  case_g1_not_stale_null case_g1_not_stale_empty case_g1_public_row_error case_g1_public_row_empty_count
  case_g1_public_row_empty_functions case_g1_read_timeout case_g1_uppercase_id case_g1_injected_count
  case_g1_apps_not_array case_g1_hook_missing case_g1_hook_other case_g1_body_empty_object case_g1_body_capture_mode
  case_duplicate_url case_duplicate_public case_h_every_read_before case_h_reverse_order
  case_g3_stub_rejects case_g3_static_and_apply case_g3_repo_static case_g3_comment_harness
  case_g4_stale_remaining case_g4_functions_changed case_g4_public_functions_changed case_g4_postcheck_unreadable
  case_g4_partial_timeout case_g4_public_error_refreshed case_partial_errors_envelope case_partial_unreadable
  case_partial_first_delete_fails
  case_dependency_missing case_internal_death
  case_internal_death_jq_gone case_internal_death_json_build case_duplicate_id case_duplicate_id_backstop
  case_link_env_invalid case_link_env_https case_h_transport_bounds case_g4_postcheck_extra_row
  case_g4_postcheck_duplicate_public case_g4_public_row_recreated case_partial_functions_moved
  case_delete_answers_other_id case_vector_tag case_first_delete_lost_unreadable case_dup_backstop_jq_fails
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
# The other direction: every lower-case backticked token in the table's reason column is in the closed list, and
# the column names exactly as many tokens as the list (a retired reason cannot linger in the runbook).
# shellcheck disable=SC2016  # literal backticks in the grep pattern
TABLE_TOKENS="$(printf '%s\n' "$RUNBOOK_TABLE" | awk -F'|' 'NR > 2 {print $2}' | grep -oE '`[a-z_]+`' | tr -d '`' | sort -u || true)"
assert_eq "no runbook reason-table token outside the closed list" "" "$(grep -vxF -f <(tr ' ' '\n' <<<"$ALL_REASONS") <<<"$TABLE_TOKENS" || true)"
assert_eq "the runbook reason column names exactly the closed list's count" "$(wc -w <<<"$ALL_REASONS" | tr -d ' ')" "$(grep -c . <<<"$TABLE_TOKENS" || true)"

# ============================================================================================================
# Source mutants: each applied with sed to a scratch copy; its target case must go RED.
# ============================================================================================================
run_mutant() {   # <name> <target-case> <sed-script> [landed-check: a function given the mutant path]
  local name="$1" tcase="$2" sedscript="$3" landed="${4:-}" dir
  MUTANTS=$((MUTANTS + 1))
  dir="$ROOT/mutant-$MUTANTS"
  scratch "$dir"
  printf '%s\n' "$sedscript" > "$ROOT/mutant-$MUTANTS.sed"
  sed -i -f "$ROOT/mutant-$MUTANTS.sed" "$dir/inngest-archive-stale-apps.sh"
  echo "MUTANT $MUTANTS: $name -> $tcase"
  if cmp -s "$SHIPPED" "$dir/inngest-archive-stale-apps.sh"; then
    echo "  FAIL: mutant '$name' did not change the script (sed anchor drifted)"; FAIL=$((FAIL + 1)); return 0
  fi
  if [ -n "$landed" ] && ! "$landed" "$dir/inngest-archive-stale-apps.sh"; then
    echo "  FAIL: mutant '$name': not every edit landed ($landed)"; FAIL=$((FAIL + 1)); return 0
  fi
  local p=$PASS f=$FAIL c=$CASES
  MUTANT_RUN=1 TARGET="$dir/inngest-archive-stale-apps.sh" run_case "$tcase" >/dev/null 2>&1
  local killed=$((FAIL - f))
  PASS=$p FAIL=$f CASES=$c
  if (( killed > 0 )); then echo "  PASS: mutant '$name' is RED ($killed failing assertion(s))"; PASS=$((PASS + 1));
  else echo "  FAIL: mutant '$name' SURVIVED: $tcase stayed green"; FAIL=$((FAIL + 1)); fi
}

echo "=== source mutants ==="
# Multi-edit mutants check each edit separately (a file-wide cmp only proves that SOME edit landed).
_landed_g1_7() { [ "$(grep -c '; _gate$' "$1")" = 1 ] && [ "$(grep -c '# apply-gate$' "$1")" = 0 ]; }
# shellcheck disable=SC2016
{
run_mutant "G1#7 refusal gate moved after the first deleteApp" case_g1_owns_functions '/^  _gate  # apply-gate$/d
s/^    DELETED_PAIRS=.*$/&; _gate/' _landed_g1_7
run_mutant "G1#11 _gql returns curl exit code" case_g1_read_timeout 's/return 0  # _gql-always-zero/return "$GQL_RC"/'
run_mutant "G3#1 by-name mutation added to DELETE_M" case_g3_static_and_apply 's/{ deleteApp(id: \$id) }/{ deleteApp(id: $id) deleteAppByName(name: "") }/'
run_mutant "G3#2 by-name built by concatenation" case_g3_static_and_apply "s/{ deleteApp(id: \\\$id) }'\$/{ deleteApp'\"ByName\"'(name: \"\") }'/"
run_mutant "G3#3 one byte of READ_Q changed" case_dry_canonical 's/functions { id } }'"'"'$/functions { id  } }'"'"'/'
run_mutant "G4#5 postcheck re-read deleted" case_apply_canonical '/^  _read_state  # postcheck-read$/d'
run_mutant "G4#6 archived set from the confirmed deletes, not the re-read" case_g4_partial_timeout 's/^      archived_json=.*# archived-from-reread$/      archived_json=$(_pairs_json "$DELETED_PAIRS")/'
run_mutant "owns_functions predicate dropped" case_g1_owns_functions '/any(\$s\[\]; \.functionCount != 0) then "owns_functions"$/d'
run_mutant "unexpected_app predicate dropped" case_g1_unexpected_app 's/elif any(\$r\[\]; \.c == "other") then "unexpected_app"/elif false then "unexpected_app"/'
run_mutant "mode default arm selects apply" case_g1_bad_mode_upper 's/^  \*) OUT_MODE="invalid" ;;$/  *) OUT_MODE="apply" ;;/'
run_mutant "public_row_error predicate dropped" case_g1_public_row_error '/then "public_row_error"$/d'
run_mutant "hook field no longer checked" case_g1_hook_missing 's/ || \[ "\${INNGEST_ARCHIVE_HOOK:-}" != "\$ARCHIVE_TAG" \]//'
run_mutant "postcheck public functionCount compare dropped" case_g4_public_functions_changed '/then "public_functions_changed"$/s/elif .* then "/elif false then "/'
run_mutant "not_stale predicate dropped" case_g1_not_stale_null '/then "not_stale"$/d'
run_mutant "duplicate_id predicate dropped" case_duplicate_id 's/if (\$r | map(\.id) | unique | length) != (\$r | length) then "duplicate_id"/if false then "duplicate_id"/'
run_mutant "apply duplicate-id backstop dropped" case_duplicate_id_backstop '/# apply-dup-backstop$/d'
run_mutant "link_env_invalid refusal dropped" case_link_env_invalid '/_refuse link_env_invalid ;;$/d'
run_mutant "_gql --max-time dropped" case_h_transport_bounds 's/ --max-time "\$3"//'
run_mutant "_gql --disable --noproxy dropped" case_h_transport_bounds "s/curl --disable --noproxy '\\*' /curl /"
run_mutant "postcheck unexpected-rows check dropped" case_g4_postcheck_extra_row '/then "postcheck_unexpected_rows"$/s/elif .* then "/elif false then "/'
run_mutant "postcheck public-row id check dropped" case_g4_public_row_recreated '/then "public_row_changed"$/s/elif .* then "/elif false then "/'
run_mutant "deleteApp id echo no longer compared" case_delete_answers_other_id 's/ and \.data\.deleteApp == \$id'"'"'/'"'"'/'
run_mutant "EXIT backstop derives ids with jq" case_internal_death_jq_gone 's/_ids_from_pairs "\$DELETED_PAIRS"; M_ARCHIVED="\$IDS_OUT"; fi  # on-exit-ids$/M_ARCHIVED=$(printf "%s" "$DELETED_PAIRS" | jq -Rr .); fi/'
run_mutant "PARTIAL comparison skipped" case_partial_functions_moved 's/^      pc=\$(_verdict "\$before_cls" true)$/      pc=none/'
run_mutant "nothing-archived delete failure reported as PARTIAL" case_partial_first_delete_fails 's/_emit_fail FAILED delete_failed "\$extra"/:/'
run_mutant "ERR_LINE trap deleted (every internal death reports line=0)" case_internal_death "/^trap 'ERR_LINE=\$LINENO' ERR\$/d"
run_mutant "unreadable re-read no longer named on a delete failure" case_first_delete_lost_unreadable '/# unreadable-reread$/d'
}

echo ""
echo "=== Results: $PASS passed, $FAIL failed; $CASES behaviour case(s), $MUTANTS mutant(s) ==="
# Floors (exact), reported via printf + exit, never through the assertion helpers.
# 49 -> 62 cases, 14 -> 25 mutants at review round 1 (measured): duplicate ids, the link env states, transport
# bounds, the postcheck shapes, the vector tag, the jq-free EXIT backstop and the PARTIAL comparison.
# 62 -> 64 cases, 25 -> 27 mutants at review round 2 (measured): the lost-first-delete + unreadable re-read case
# and the backstop jq failure case; the ERR_LINE trap and the unreadable-reread token mutants.
EXPECTED_CASES=64
EXPECTED_MUTANTS=27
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
