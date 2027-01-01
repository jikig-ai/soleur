#!/usr/bin/env bash
# Suite for scripts/merge-queue-jump.sh (#11678, #14839-09): the deliberate
# queue-jump helper. The contract under test: --reason always required, --yes
# required on non-TTY stdin, never-armed refusal, already-queued refusal
# (upfront and post-confirm), required status checks on HEAD green (and
# re-checked post-confirm if HEAD moved), expectedHeadOid re-read before the
# mutation, sanitized GraphQL error surfacing, merged exits 0 (first probe OR
# during confirm), attribution-post failure exits 3, every refusal exits 1.
#
# SEAM: a PATH `gh` stub serves synthesized GraphQL and REST responses, records
# every argv line to GH_CALLS, and refuses unknown calls (exit 64). Flags:
#   GH_FIX_ARMED=false   -> autoMergeRequest null, isInMergeQueue false
#   GH_FIX_INQ=true      -> isInMergeQueue true on every probe
#   GH_FIX_INQ2=true     -> isInMergeQueue true from the second probe onwards
#   GH_FIX_STATE=CLOSED  -> pullRequest.state CLOSED
#   GH_FIX_MERGED=1      -> every probe reports merged=true
#   GH_FIX_MERGEBETWEEN  -> the SECOND probe onwards reports merged=true
#   GH_FIX_RULES=...     -> rules/branches/* --slurp JSON override
#   GH_FIX_RULES_FAIL=1  -> rules/branches/* exits 1
#   GH_FIX_CHECKS=...    -> commits/*/check-runs* --slurp JSON (__SHA__ expands)
#   GH_FIX_CHECKS2=...   -> second check-runs call override (__SHA__ expands)
#   GH_FIX_CHECKS_FAIL=1 -> commits/*/check-runs* exits 1
#   GH_FIX_STATUS=...    -> commits/*/status --slurp JSON override
#   GH_FIX_STATUS_FAIL=1 -> commits/*/status exits 1
#   GH_FIX_MUTFAIL=1     -> mutation call exits 1
#   GH_FIX_MUT_OUT=...   -> mutation stdout payload
#   GH_FIX_MUT_ERR=...   -> mutation stderr payload
#   GH_FIX_PROBE_OUT=... -> probe stdout payload
#   GH_FIX_COMMENTFAIL=1 -> `gh pr comment` exits 1
# shellcheck disable=SC2016,SC2329
export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
SUT="$REPO_ROOT/scripts/merge-queue-jump.sh"

passes=0; fails=0; FAILED=()
pass() { passes=$((passes + 1)); echo "  PASS: $1"; }
fail() { fails=$((fails + 1)); FAILED+=("$1"); echo "  FAIL: $1" >&2; }
_iv_p="$passes"; _iv_f="$fails"; _iv_n="${#FAILED[@]}"
{ pass "self-test"; fail "self-test"; } >/dev/null 2>&1
if [[ "$passes" -ne $((_iv_p + 1)) || "$fails" -ne $((_iv_f + 1)) || "${#FAILED[@]}" -ne $((_iv_n + 1)) ]]; then
  printf '[FATAL] instrument self-test\n' >&2; exit 1
fi
passes=0; fails=0; FAILED=()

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
command -v jq >/dev/null 2>&1 || { echo "[FATAL] jq not found" >&2; exit 2; }

WORK="$(mktemp -d)"; assert_fixture_dir "$WORK"
trap 'rm -rf "$WORK"' EXIT
BIN="$WORK/bin"; assert_fixture_dir "$BIN"; mkdir -p "$BIN" || exit 2

cat > "$BIN/gh" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
printf '%s\n' "$*" >> "${GH_CALLS:?}"
args="$*"
emit() { # emit <json-or-text> honoring a trailing --jq filter
  local data="$1" jqf=""
  case "$args" in *"--jq"*) jqf="${args##*--jq }"; jqf="${jqf%% *}";; esac
  if [[ -n "$jqf" ]]; then jq -r "$jqf" <<<"$data"; else printf '%s\n' "$data"; fi
}
pr_json() { # pr_json <merged> [<head>] [<inq>]
  local merged_v="${1:-false}" head_v="${2:-${GH_FIX_HEAD:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}}" inq_v="${3:-${GH_FIX_INQ:-false}}"
  printf '{"data":{"repository":{"mergeQueue":{"entries":{"totalCount":%s}},"pullRequest":{"id":"PR_x","state":"%s","merged":%s,"isInMergeQueue":%s,"headRefOid":"%s","baseRefName":"%s","autoMergeRequest":%s,"mergeQueueEntry":%s}}}}' \
    "${GH_FIX_DEPTH:-2}" "${GH_FIX_STATE:-OPEN}" "$merged_v" "$inq_v" \
    "$head_v" "${GH_FIX_BASE:-main}" \
    "$( [[ "${GH_FIX_ARMED:-true}" == true ]] && printf '{"enabledAt":"2026-10-31T00:00:00Z"}' || printf 'null' )" \
    "$( [[ "$inq_v" == true ]] && printf '{"position":3,"state":"QUEUED"}' || printf 'null' )"
}
case "$args" in
  repo\ view*) emit "jikig-ai/soleur" ;;
  api\ user*)  emit '{"login":"operator-test"}' ;;
  pr\ comment*) [[ "${GH_FIX_COMMENTFAIL:-}" == 1 ]] && exit 1 || { echo posted; exit 0; } ;;
  api*repos/jikig-ai/soleur/rules/branches/*)
    if [[ "${GH_FIX_RULES_FAIL:-}" == 1 ]]; then
      printf '%s\n' "${GH_FIX_RULES_ERR:-gh: HTTP 500 rules}" >&2
      exit 1
    fi
    if [[ -n "${GH_FIX_RULES:-}" ]]; then
      printf '%s\n' "$GH_FIX_RULES"
    else
      printf '%s\n' '[[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"test","integration_id":15368}]}}]]'
    fi
    ;;
  api*repos/jikig-ai/soleur/commits/*/check-runs*)
    if [[ "${GH_FIX_CHECKS_FAIL:-}" == 1 ]]; then
      printf '%s\n' "${GH_FIX_CHECKS_ERR:-gh: HTTP 500 check-runs}" >&2
      exit 1
    fi
    sha="${args#*commits/}"
    sha="${sha%%/check-runs*}"
    cn=$(grep -c '/check-runs' "${GH_CALLS}" 2>/dev/null); cn="${cn//[[:space:]]/}"
    if [[ "${cn:-0}" -ge 2 && -n "${GH_FIX_CHECKS2:-}" ]]; then
      printf '%s\n' "${GH_FIX_CHECKS2//__SHA__/$sha}"
    elif [[ -n "${GH_FIX_CHECKS:-}" ]]; then
      printf '%s\n' "${GH_FIX_CHECKS//__SHA__/$sha}"
    else
      printf '[{"check_runs":[{"id":101,"name":"test","head_sha":"%s","status":"completed","conclusion":"success","app":{"id":15368},"check_suite":{"id":500}}]}]\n' "$sha"
    fi
    ;;
  api*repos/jikig-ai/soleur/commits/*/status*)
    if [[ "${GH_FIX_STATUS_FAIL:-}" == 1 ]]; then
      printf '%s\n' "${GH_FIX_STATUS_ERR:-gh: HTTP 500 status}" >&2
      exit 1
    fi
    if [[ -n "${GH_FIX_STATUS:-}" ]]; then
      printf '%s\n' "$GH_FIX_STATUS"
    else
      printf '%s\n' '[{"statuses":[]}]'
    fi
    ;;
  api\ graphql*)
    if [[ "$args" == *enqueuePullRequest* ]]; then
      # the mutation must be a jump, bound with raw-field vars (-F, literal)
      [[ "$args" == *"jump:true"* ]] || { echo "stub gh: mutation lacks jump:true" >&2; exit 64; }
      [[ "$args" == *"-F pr="* && "$args" == *"-F oid="* ]] || { echo "stub gh: mutation vars not -F bound" >&2; exit 64; }
      [[ -n "${GH_FIX_MUT_ERR:-}" ]] && printf '%s\n' "$GH_FIX_MUT_ERR" >&2
      [[ -n "${GH_FIX_MUT_OUT:-}" ]] && printf '%s\n' "$GH_FIX_MUT_OUT"
      [[ "${GH_FIX_MUTFAIL:-}" == 1 ]] && exit 1
      [[ -n "${GH_FIX_MUT_OUT:-}" ]] && exit 0
      emit '{"data":{"enqueuePullRequest":{"mergeQueueEntry":{"position":1,"state":"QUEUED"},"clientMutationId":null}}}'
    else
      # the probe binds $o/$n/$pr by name — a renamed variable is a dead probe (P0 class)
      [[ "$args" == *"-F o="* && "$args" == *"-F n="* && "$args" == *"-F pr="* ]] \
        || { echo "stub gh: probe vars not bound as -F o=/n=/pr=" >&2; exit 64; }
      n=$(grep -c 'api graphql' "${GH_CALLS}" 2>/dev/null); n="${n//[[:space:]]/}"
      if [[ -n "${GH_FIX_PROBE_OUT:-}" && "${n:-0}" -eq 1 ]]; then
        printf '%s\n' "$GH_FIX_PROBE_OUT"
        [[ "${GH_FIX_PROBEFAIL:-}" == 1 ]] && exit 1 || exit 0
      fi
      [[ "${GH_FIX_PROBEFAIL:-}" == 1 && "${n:-0}" -eq 1 ]] && { echo "gh: HTTP 500" >&2; exit 1; }
      [[ "${GH_FIX_PROBEFAIL:-}" == 2 && "${n:-0}" -eq 2 ]] && { echo "gh: HTTP 500" >&2; exit 1; }
      h="${GH_FIX_HEAD:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}"
      [[ "${n:-0}" -ge 2 && -n "${GH_FIX_HEAD2:-}" ]] && h="$GH_FIX_HEAD2"
      iq="${GH_FIX_INQ:-false}"
      [[ "${n:-0}" -ge 2 && -n "${GH_FIX_INQ2:-}" ]] && iq="$GH_FIX_INQ2"
      if [[ "${GH_FIX_MERGED:-}" == 1 ]]; then emit "$(pr_json true "$h" "$iq")"
      elif [[ "${GH_FIX_MERGEBETWEEN:-}" == 1 && "${n:-0}" -ge 2 ]]; then emit "$(pr_json true "$h" "$iq")"
      else emit "$(pr_json false "$h" "$iq")"; fi
    fi ;;
  *) exit 64 ;;
esac
STUB
chmod +x "$BIN/gh"

export PATH="$BIN:$PATH"
export GH_CALLS="$WORK/calls"; : > "$GH_CALLS"

t() { # t <name> <want_rc> <substring-in-combined-output-or---> env... -- argv...
  local name="$1" want="$2" needle="$3"; shift 3
  local envargs=()
  while [[ $# -gt 0 && "$1" != -- ]]; do envargs+=("$1"); shift; done
  shift
  : > "$GH_CALLS"
  local out rc
  out="$(env "${envargs[@]}" bash "$SUT" "$@" </dev/null 2>&1)"; rc=$?
  if [[ "$rc" -ne "$want" ]]; then fail "$name (rc=$rc want=$want out=$out)"; return; fi
  if [[ "$needle" != "-" && "$out" != *"$needle"* ]]; then fail "$name (missing '$needle' in: $out)"; return; fi
  pass "$name"
}

t help-rc            0 "Usage"                          -- --help
t no-reason          1 "--reason is required"           -- 42 --yes
t non-tty-no-yes     1 "requires --yes"                 -- 42 --reason "hotfix"
t not-armed-refuse   1 "no auto-merge armed"            GH_FIX_ARMED=false -- 42 --reason r --yes
t armed-happy        0 "jumped PR #42"                  -- 42 --reason "prod down" --yes
t already-merged     0 "already merged"                 GH_FIX_MERGED=1 -- 42 --reason r --yes
t merged-in-confirm  0 "merged during confirmation"     GH_FIX_MERGEBETWEEN=1 -- 42 --reason r --yes
t mutation-fail      1 "rejected"                       GH_FIX_MUTFAIL=1 -- 42 --reason r --yes
t unattributed       3 "attribution incomplete"         GH_FIX_COMMENTFAIL=1 -- 42 --reason r --yes
t closed-refuse      1 "is CLOSED"                      GH_FIX_STATE=CLOSED -- 42 --reason r --yes
t blank-reason       1 "--reason is required"           -- 42 --reason "   " --yes
t nonmain-refuse     1 "does not target main"           GH_FIX_BASE=develop -- 42 --reason r --yes
t probe1-fail        1 "probe failed"                   GH_FIX_PROBEFAIL=1 -- 42 --reason r --yes
t probe2-fail        1 "re-probe failed"                GH_FIX_PROBEFAIL=2 -- 42 --reason r --yes

# inqueue-refuse: upfront isInMergeQueue=true refuses with runbook anchor on stderr and 0 mutations.
: > "$GH_CALLS"
env GH_FIX_INQ=true bash "$SUT" 42 --reason "prod down" --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
err_only="$(cat "$WORK/err")"
if [[ "$rc" -eq 1 ]] && [[ "$err_only" == *"#manual-dequeue--re-enqueue-only-if-the-mutation-is-rejected"* ]] && ! grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  pass "inqueue-refuse"
else
  fail "inqueue-refuse (rc=$rc err=$err_only calls=$(tr '\n' '|' < "$GH_CALLS"))"
fi

# post-confirm-inqueue-refuse: entering queue between probe 1 and probe 2 refuses with runbook anchor on stderr and 0 mutations.
: > "$GH_CALLS"
env GH_FIX_INQ=false GH_FIX_INQ2=true bash "$SUT" 42 --reason "prod down" --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
err_only="$(cat "$WORK/err")"
if [[ "$rc" -eq 1 ]] && [[ "$err_only" == *"#manual-dequeue--re-enqueue-only-if-the-mutation-is-rejected"* ]] && ! grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  pass "post-confirm-inqueue-refuse"
else
  fail "post-confirm-inqueue-refuse (rc=$rc err=$err_only calls=$(tr '\n' '|' < "$GH_CALLS"))"
fi

# checks-green: required checks with success + skipped-with-green-sibling succeed and skip /status when all integration_ids are non-null.
: > "$GH_CALLS"
env GH_FIX_RULES='[[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"test","integration_id":15368},{"context":"docs-check","integration_id":15368}]}}]]' \
    GH_FIX_CHECKS='[{"check_runs":[{"id":101,"name":"test","head_sha":"__SHA__","status":"completed","conclusion":"success","app":{"id":15368},"check_suite":{"id":500}},{"id":102,"name":"docs-check","head_sha":"__SHA__","status":"completed","conclusion":"skipped","app":{"id":15368},"check_suite":{"id":500}}]}]' \
    bash "$SUT" 42 --reason "prod down" --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
if [[ "$rc" -eq 0 ]] && grep -q 'jumped PR #42' "$WORK/out" && ! grep -q '/status' "$GH_CALLS"; then
  pass "checks-green"
else
  fail "checks-green (rc=$rc out=$(cat "$WORK/out") err=$(cat "$WORK/err") calls=$(tr '\n' '|' < "$GH_CALLS"))"
fi

# checks-null-integration-status: required check with integration_id=null consults commits/*/status.
: > "$GH_CALLS"
env GH_FIX_RULES='[[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"cla/check","integration_id":null}]}}]]' \
    GH_FIX_CHECKS='[{"check_runs":[]}]' \
    GH_FIX_STATUS='[{"statuses":[{"context":"cla/check","state":"success","id":1}]}]' \
    bash "$SUT" 42 --reason "prod down" --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
if [[ "$rc" -eq 0 ]] && grep -q '/status' "$GH_CALLS"; then
  pass "checks-null-integration-status-green"
else
  fail "checks-null-integration-status-green (rc=$rc err=$(cat "$WORK/err"))"
fi

# checks-failing: failing required check (plus skipped-after-failure sibling) refuses before mutation naming each check.
: > "$GH_CALLS"
env GH_FIX_RULES='[[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"test","integration_id":15368},{"context":"skipped-job","integration_id":15368}]}}]]' \
    GH_FIX_CHECKS='[{"check_runs":[{"id":101,"name":"test","head_sha":"__SHA__","status":"completed","conclusion":"failure","app":{"id":15368},"check_suite":{"id":500}},{"id":102,"name":"skipped-job","head_sha":"__SHA__","status":"completed","conclusion":"skipped","app":{"id":15368},"check_suite":{"id":500}}]}]' \
    bash "$SUT" 42 --reason "prod down" --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
err_only="$(cat "$WORK/err")"
if [[ "$rc" -eq 1 ]] && [[ "$err_only" == *"test: FAILED"* ]] && [[ "$err_only" == *"skipped-job: FAILED"* ]] && ! grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  pass "checks-failing"
else
  fail "checks-failing (rc=$rc err=$err_only)"
fi

# checks-pending: in_progress required check refuses before mutation.
: > "$GH_CALLS"
env GH_FIX_CHECKS='[{"check_runs":[{"id":101,"name":"test","head_sha":"__SHA__","status":"in_progress","conclusion":null,"app":{"id":15368},"check_suite":{"id":500}}]}]' \
    bash "$SUT" 42 --reason "prod down" --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
err_only="$(cat "$WORK/err")"
if [[ "$rc" -eq 1 ]] && [[ "$err_only" == *"test: PENDING"* ]] && ! grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  pass "checks-pending"
else
  fail "checks-pending (rc=$rc err=$err_only)"
fi

# checks-absent: missing (or wrong app.id) required check refuses before mutation.
: > "$GH_CALLS"
env GH_FIX_CHECKS='[{"check_runs":[{"id":101,"name":"test","head_sha":"__SHA__","status":"completed","conclusion":"success","app":{"id":99999},"check_suite":{"id":500}}]}]' \
    bash "$SUT" 42 --reason "prod down" --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
err_only="$(cat "$WORK/err")"
if [[ "$rc" -eq 1 ]] && [[ "$err_only" == *"test: ABSENT"* ]] && ! grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  pass "checks-absent"
else
  fail "checks-absent (rc=$rc err=$err_only)"
fi

# checks-recheck-on-head-move: head moves between probe 1 (green) and probe 2 (red) -> refuses before mutation.
: > "$GH_CALLS"
env GH_FIX_HEAD=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
    GH_FIX_HEAD2=cccccccccccccccccccccccccccccccccccccccc \
    GH_FIX_CHECKS='[{"check_runs":[{"id":101,"name":"test","head_sha":"__SHA__","status":"completed","conclusion":"success","app":{"id":15368},"check_suite":{"id":500}}]}]' \
    GH_FIX_CHECKS2='[{"check_runs":[{"id":201,"name":"test","head_sha":"__SHA__","status":"completed","conclusion":"failure","app":{"id":15368},"check_suite":{"id":600}}]}]' \
    bash "$SUT" 42 --reason "prod down" --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
err_only="$(cat "$WORK/err")"
if [[ "$rc" -eq 1 ]] && [[ "$err_only" == *"test: FAILED"* ]] && grep -q 'commits/cccccccccccccccccccccccccccccccccccccccc/check-runs' "$GH_CALLS" && ! grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  pass "checks-recheck-on-head-move"
else
  fail "checks-recheck-on-head-move (rc=$rc err=$err_only calls=$(tr '\n' '|' < "$GH_CALLS"))"
fi

# checks-api-error-fail-closed: rules or check-runs API error fails closed without mutating.
: > "$GH_CALLS"
env GH_FIX_RULES_FAIL=1 bash "$SUT" 42 --reason r --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
if [[ "$rc" -eq 1 ]] && grep -q 'HTTP 500 rules' "$WORK/err" && ! grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  pass "checks-rules-api-error-fail-closed"
else
  fail "checks-rules-api-error-fail-closed (rc=$rc err=$(cat "$WORK/err"))"
fi

# GraphQL .errors[].message surfaced (both rc=1 and rc=0 with errors array).
: > "$GH_CALLS"
env GH_FIX_MUTFAIL=1 GH_FIX_MUT_OUT='{"errors":[{"message":"Pull request is already queued"},{"message":"Queue locked"}]}' \
    bash "$SUT" 42 --reason r --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
err_only="$(cat "$WORK/err")"
if [[ "$rc" -eq 1 ]] && [[ "$err_only" == *"Pull request is already queued; Queue locked"* ]]; then
  pass "graphql-errors-message-rc1"
else
  fail "graphql-errors-message-rc1 (rc=$rc err=$err_only)"
fi

: > "$GH_CALLS"
env GH_FIX_MUT_OUT='{"data":null,"errors":[{"message":"Stale expectedHeadOid"}]}' \
    bash "$SUT" 42 --reason r --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
err_only="$(cat "$WORK/err")"
if [[ "$rc" -eq 1 ]] && [[ "$err_only" == *"Stale expectedHeadOid"* ]]; then
  pass "graphql-errors-message-rc0"
else
  fail "graphql-errors-message-rc0 (rc=$rc err=$err_only)"
fi

# GraphQL raw stderr fallback when output is non-JSON.
: > "$GH_CALLS"
env GH_FIX_MUTFAIL=1 GH_FIX_MUT_ERR='gh: HTTP 502 Bad Gateway' \
    bash "$SUT" 42 --reason r --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
err_only="$(cat "$WORK/err")"
if [[ "$rc" -eq 1 ]] && [[ "$err_only" == *"gh: HTTP 502 Bad Gateway"* ]]; then
  pass "graphql-raw-stderr-fallback"
else
  fail "graphql-raw-stderr-fallback (rc=$rc err=$err_only)"
fi

# GraphQL error sanitization: multiline + ESC + BEL + >300 chars -> single line, no control bytes, <=300 char payload.
: > "$GH_CALLS"
long_pad="$(printf 'x%.0s' $(seq 1 320))"
dirty_payload="$(jq -cn --arg m $'line1\nline2\x1b[31mred\x07'"${long_pad}TAIL_SHOULD_BE_CUT" '{errors:[{message:$m}]}')"
env GH_FIX_MUTFAIL=1 GH_FIX_MUT_OUT="$dirty_payload" \
    bash "$SUT" 42 --reason r --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
err_only="$(cat "$WORK/err")"
line_count="$(wc -l < "$WORK/err" | tr -d '[:space:]')"
payload_after="${err_only#*rejected: }"
has_cntrl=0
if LC_ALL=C grep -q '[[:cntrl:]]' <<<"$err_only"; then has_cntrl=1; fi
if [[ "$rc" -eq 1 && "$line_count" -eq 1 && "$has_cntrl" -eq 0 \
      && "$err_only" == *"line1 line2[31mred"* \
      && "$err_only" != *"TAIL_SHOULD_BE_CUT"* \
      && "${#payload_after}" -le 300 ]]; then
  pass "graphql-error-sanitization"
else
  fail "graphql-error-sanitization (rc=$rc lines=$line_count cntrl=$has_cntrl len=${#payload_after} err=$err_only)"
fi

# Probe GraphQL .errors[].message surfaced.
: > "$GH_CALLS"
env GH_FIX_PROBE_OUT='{"errors":[{"message":"Could not resolve to a PullRequest"}]}' \
    bash "$SUT" 42 --reason r --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
err_only="$(cat "$WORK/err")"
if [[ "$rc" -eq 1 ]] && [[ "$err_only" == *"Could not resolve to a PullRequest"* ]] && ! grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  pass "probe-graphql-errors-message"
else
  fail "probe-graphql-errors-message (rc=$rc err=$err_only)"
fi

# refusals must never reach the mutation — a refused jump that still mutates is a P1.
for row in "GH_FIX_ARMED=false" "GH_FIX_INQ=true" "GH_FIX_STATE=CLOSED" "GH_FIX_BASE=develop"; do
  : > "$GH_CALLS"
  env "$row" bash "$SUT" 42 --reason r --yes </dev/null >/dev/null 2>&1 || true
  if grep -q 'enqueuePullRequest' "$GH_CALLS"; then fail "refusal path $row still attempted the mutation"
  else pass "refusal path $row never mutates"; fi
done

# mutation must carry expectedHeadOid == the SECOND (post-confirm) probed head:
: > "$GH_CALLS"
env GH_FIX_HEAD=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
    GH_FIX_HEAD2=cccccccccccccccccccccccccccccccccccccccc \
    bash "$SUT" 42 --reason r --yes </dev/null >/dev/null 2>&1
if grep -q -- '-F oid=cccccccccccccccccccccccccccccccccccccccc' "$GH_CALLS" \
   && ! grep -q -- '-F oid=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb' "$GH_CALLS"; then
  pass "mutation pins expectedHeadOid to the re-read head, not the first probe"
else fail "mutation expectedHeadOid pin (calls: $(tr '\n' '|' < "$GH_CALLS"))"; fi

# attribution must carry --reason verbatim on the PR:
: > "$GH_CALLS"
bash "$SUT" 42 --reason "prod down" --yes </dev/null >/dev/null 2>&1
if grep -q 'pr comment 42' "$GH_CALLS" && grep -q 'prod down' "$GH_CALLS"; then
  pass "attribution posts --reason on the PR"
else fail "attribution posts --reason (calls: $(tr '\n' '|' < "$GH_CALLS"))"; fi

# already-merged PR must NOT call the mutation:
: > "$GH_CALLS"
env GH_FIX_MERGED=1 bash "$SUT" 42 --reason r --yes </dev/null >/dev/null 2>&1
if grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  fail "already-merged PR still attempted the mutation"
else pass "already-merged PR never mutates"; fi

printf 'merge-queue-jump.test.sh: %d passed, %d failed\n' "$passes" "$fails"
[[ "$fails" -eq 0 ]] || { printf 'FAILED rows:\n' >&2; printf '  %s\n' "${FAILED[@]}" >&2; exit 1; }
[[ "$passes" -ge 35 ]] || { printf '[FATAL] pass floor: %d < 35\n' "$passes" >&2; exit 1; }
