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
#   GH_FIX_ARMED2=false  -> autoMergeRequest null from the second probe onwards
#   GH_FIX_INQ=true      -> isInMergeQueue true on every probe
#   GH_FIX_INQ2=true     -> isInMergeQueue true from the second probe onwards
#   GH_FIX_STATE=CLOSED  -> pullRequest.state CLOSED
#   GH_FIX_STATE2=CLOSED -> pullRequest.state CLOSED from the second probe onwards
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
refuse() {
  printf 'REFUSED: %s | argv: %s\n' "$1" "$args" >> "${GH_REFUSALS:?}"
  printf 'stub gh refused: %s (%s)\n' "$1" "$args" >&2
  exit 64
}
emit() { # emit <json-or-text> honoring a trailing --jq filter
  local data="$1" jqf=""
  case "$args" in *"--jq"*) jqf="${args##*--jq }"; jqf="${jqf%% *}";; esac
  if [[ -n "$jqf" ]]; then jq -r "$jqf" <<<"$data"; else printf '%s\n' "$data"; fi
}
pr_json() { # pr_json <merged> [<head>] [<inq>] [<armed>] [<state>]
  local merged_v="${1:-false}" head_v="${2:-${GH_FIX_HEAD:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}}"
  local inq_v="${3:-${GH_FIX_INQ:-false}}" armed_v="${4:-${GH_FIX_ARMED:-true}}" state_v="${5:-${GH_FIX_STATE:-OPEN}}"
  printf '{"data":{"repository":{"mergeQueue":{"entries":{"totalCount":%s}},"pullRequest":{"id":"PR_x","state":"%s","merged":%s,"isInMergeQueue":%s,"headRefOid":"%s","baseRefName":"%s","autoMergeRequest":%s,"mergeQueueEntry":%s}}}}' \
    "${GH_FIX_DEPTH:-2}" "$state_v" "$merged_v" "$inq_v" \
    "$head_v" "${GH_FIX_BASE:-main}" \
    "$( [[ "$armed_v" == true ]] && printf '{"enabledAt":"2026-10-31T00:00:00Z"}' || printf 'null' )" \
    "$( [[ "$inq_v" == true ]] && printf '{"position":3,"state":"QUEUED"}' || printf 'null' )"
}
exp_head1="${GH_FIX_HEAD:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}"
exp_head2="${GH_FIX_HEAD2:-$exp_head1}"
case "$args" in
  repo\ view*)
    [[ "$args" == "repo view --json nameWithOwner -q .nameWithOwner" ]] || refuse "unexpected repo view argv"
    emit "jikig-ai/soleur"
    ;;
  api\ user*)
    [[ "$args" == "api user --jq .login" ]] || refuse "unexpected api user argv"
    emit '{"login":"operator-test"}'
    ;;
  pr\ comment*)
    [[ "$args" == "pr comment "*" -R jikig-ai/soleur --body "* ]] || refuse "unexpected pr comment argv"
    [[ "${GH_FIX_COMMENTFAIL:-}" == 1 ]] && exit 1 || { echo posted; exit 0; }
    ;;
  api*repos/jikig-ai/soleur/rules/branches/*)
    [[ "$#" -eq 4 && "$1" == "api" && "$2" == "--paginate" && "$3" == "--slurp" && "$4" == "repos/jikig-ai/soleur/rules/branches/"* ]] \
      || refuse "rules endpoint must pass --paginate --slurp and exact path"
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
    [[ "$#" -eq 4 && "$1" == "api" && "$2" == "--paginate" && "$3" == "--slurp" ]] \
      || refuse "check-runs endpoint must pass --paginate --slurp"
    [[ "$4" == "repos/jikig-ai/soleur/commits/"*"/check-runs?per_page=100&filter=all" ]] \
      || refuse "check-runs endpoint must carry ?per_page=100&filter=all"
    sha="${4#repos/jikig-ai/soleur/commits/}"
    sha="${sha%/check-runs?per_page=100&filter=all}"
    [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || refuse "check-runs non-40-hex sha: $sha"
    cn=$(grep -c '/check-runs' "${GH_CALLS}" 2>/dev/null || true); cn="${cn//[[:space:]]/}"
    if [[ "${cn:-0}" -le 1 ]]; then
      [[ "$sha" == "$exp_head1" ]] || refuse "check-runs 1st sha mismatch: got=$sha want=$exp_head1"
    else
      [[ "$sha" == "$exp_head2" ]] || refuse "check-runs 2nd sha mismatch: got=$sha want=$exp_head2"
    fi
    if [[ "${GH_FIX_CHECKS_FAIL:-}" == 1 ]]; then
      printf '%s\n' "${GH_FIX_CHECKS_ERR:-gh: HTTP 500 check-runs}" >&2
      exit 1
    fi
    if [[ "${cn:-0}" -ge 2 && -n "${GH_FIX_CHECKS2:-}" ]]; then
      printf '%s\n' "${GH_FIX_CHECKS2//__SHA__/$sha}"
    elif [[ -n "${GH_FIX_CHECKS:-}" ]]; then
      printf '%s\n' "${GH_FIX_CHECKS//__SHA__/$sha}"
    else
      printf '[{"check_runs":[{"id":101,"name":"test","head_sha":"%s","status":"completed","conclusion":"success","app":{"id":15368},"check_suite":{"id":500}}]}]\n' "$sha"
    fi
    ;;
  api*repos/jikig-ai/soleur/commits/*/status*)
    [[ "$#" -eq 4 && "$1" == "api" && "$2" == "--paginate" && "$3" == "--slurp" ]] \
      || refuse "status endpoint must pass --paginate --slurp"
    [[ "$4" == "repos/jikig-ai/soleur/commits/"*"/status?per_page=100" ]] \
      || refuse "status endpoint must carry ?per_page=100"
    sha="${4#repos/jikig-ai/soleur/commits/}"
    sha="${sha%/status?per_page=100}"
    [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || refuse "status non-40-hex sha: $sha"
    [[ "$sha" == "$exp_head1" || "$sha" == "$exp_head2" ]] || refuse "status unexpected sha: $sha"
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
      # the mutation must be a jump, bound with raw string -f vars (never -F)
      [[ "$args" == *"jump:true"* ]] || refuse "mutation lacks jump:true"
      [[ "$args" == *"-f pr="* && "$args" == *"-f oid="* && "$args" != *"-F pr="* && "$args" != *"-F oid="* ]] \
        || refuse "mutation string vars must be -f bound"
      [[ "$args" == *"-f oid=$exp_head2"* ]] || refuse "mutation oid mismatch (want $exp_head2)"
      [[ -n "${GH_FIX_MUT_ERR:-}" ]] && printf '%s\n' "$GH_FIX_MUT_ERR" >&2
      [[ -n "${GH_FIX_MUT_OUT:-}" ]] && printf '%s\n' "$GH_FIX_MUT_OUT"
      [[ "${GH_FIX_MUTFAIL:-}" == 1 ]] && exit 1
      [[ -n "${GH_FIX_MUT_OUT:-}" ]] && exit 0
      emit '{"data":{"enqueuePullRequest":{"mergeQueueEntry":{"position":1,"state":"QUEUED"},"clientMutationId":null}}}'
    else
      # the probe binds $o/$n as raw strings (-f) and $pr as Int! (-F)
      [[ "$args" == *"-f o="* && "$args" == *"-f n="* && "$args" == *"-F pr="* && "$args" != *"-F o="* && "$args" != *"-F n="* ]] \
        || refuse "probe vars must be bound as -f o=, -f n=, -F pr="
      n=$(grep -c 'api graphql' "${GH_CALLS}" 2>/dev/null || true); n="${n//[[:space:]]/}"
      if [[ -n "${GH_FIX_PROBE_OUT:-}" && "${n:-0}" -eq 1 ]]; then
        printf '%s\n' "$GH_FIX_PROBE_OUT"
        [[ "${GH_FIX_PROBEFAIL:-}" == 1 ]] && exit 1 || exit 0
      fi
      [[ "${GH_FIX_PROBEFAIL:-}" == 1 && "${n:-0}" -eq 1 ]] && { echo "gh: HTTP 500" >&2; exit 1; }
      [[ "${GH_FIX_PROBEFAIL:-}" == 2 && "${n:-0}" -eq 2 ]] && { echo "gh: HTTP 500" >&2; exit 1; }
      h="$exp_head1"
      [[ "${n:-0}" -ge 2 ]] && h="$exp_head2"
      iq="${GH_FIX_INQ:-false}"
      [[ "${n:-0}" -ge 2 && -n "${GH_FIX_INQ2:-}" ]] && iq="$GH_FIX_INQ2"
      ar="${GH_FIX_ARMED:-true}"
      [[ "${n:-0}" -ge 2 && -n "${GH_FIX_ARMED2:-}" ]] && ar="$GH_FIX_ARMED2"
      st="${GH_FIX_STATE:-OPEN}"
      [[ "${n:-0}" -ge 2 && -n "${GH_FIX_STATE2:-}" ]] && st="$GH_FIX_STATE2"
      if [[ "${GH_FIX_MERGED:-}" == 1 ]]; then emit "$(pr_json true "$h" "$iq" "$ar" "$st")"
      elif [[ "${GH_FIX_MERGEBETWEEN:-}" == 1 && "${n:-0}" -ge 2 ]]; then emit "$(pr_json true "$h" "$iq" "$ar" "$st")"
      else emit "$(pr_json false "$h" "$iq" "$ar" "$st")"; fi
    fi ;;
  *) refuse "unexpected gh subcommand" ;;
esac
STUB
chmod +x "$BIN/gh"

export PATH="$BIN:$PATH"
export GH_CALLS="$WORK/calls"; : > "$GH_CALLS"
export GH_REFUSALS="$WORK/refusals"; : > "$GH_REFUSALS"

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
if [[ "$rc" -eq 1 ]] && [[ "$err_only" == *"entered the merge queue during confirmation"* ]] && [[ "$err_only" == *"#manual-dequeue--re-enqueue-only-if-the-mutation-is-rejected"* ]] && ! grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  pass "post-confirm-inqueue-refuse"
else
  fail "post-confirm-inqueue-refuse (rc=$rc err=$err_only calls=$(tr '\n' '|' < "$GH_CALLS"))"
fi

# post-confirm-lost-auto-merge: auto-merge disarmed during confirmation refuses with accurate message and 0 mutations.
: > "$GH_CALLS"
env GH_FIX_ARMED=true GH_FIX_ARMED2=false bash "$SUT" 42 --reason "prod down" --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
err_only="$(cat "$WORK/err")"
if [[ "$rc" -eq 1 ]] && [[ "$err_only" == *"lost auto-merge during confirmation"* ]] && ! grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  pass "post-confirm-lost-auto-merge"
else
  fail "post-confirm-lost-auto-merge (rc=$rc err=$err_only)"
fi

# post-confirm-closed-refuse: PR closed during confirmation refuses before mutation.
: > "$GH_CALLS"
env GH_FIX_STATE=OPEN GH_FIX_STATE2=CLOSED bash "$SUT" 42 --reason "prod down" --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
err_only="$(cat "$WORK/err")"
if [[ "$rc" -eq 1 ]] && [[ "$err_only" == *"is CLOSED after confirmation"* ]] && ! grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  pass "post-confirm-closed-refuse"
else
  fail "post-confirm-closed-refuse (rc=$rc err=$err_only)"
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

# checks-recheck-on-head-move: head moves between probe 1 (green) and probe 2 (red) -> refuses before mutation, caching ruleset fetch for same base.
: > "$GH_CALLS"
env GH_FIX_HEAD=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
    GH_FIX_HEAD2=cccccccccccccccccccccccccccccccccccccccc \
    GH_FIX_CHECKS='[{"check_runs":[{"id":101,"name":"test","head_sha":"__SHA__","status":"completed","conclusion":"success","app":{"id":15368},"check_suite":{"id":500}}]}]' \
    GH_FIX_CHECKS2='[{"check_runs":[{"id":201,"name":"test","head_sha":"__SHA__","status":"completed","conclusion":"failure","app":{"id":15368},"check_suite":{"id":600}}]}]' \
    bash "$SUT" 42 --reason "prod down" --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
err_only="$(cat "$WORK/err")"
rules_calls="$(grep -c 'rules/branches/' "$GH_CALLS" 2>/dev/null || true)"; rules_calls="${rules_calls//[[:space:]]/}"
if [[ "$rc" -eq 1 ]] && [[ "$err_only" == *"test: FAILED"* ]] \
   && grep -q 'commits/cccccccccccccccccccccccccccccccccccccccc/check-runs' "$GH_CALLS" \
   && [[ "${rules_calls:-0}" -eq 1 ]] \
   && ! grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  pass "checks-recheck-on-head-move"
else
  fail "checks-recheck-on-head-move (rc=$rc rules_calls=$rules_calls err=$err_only calls=$(tr '\n' '|' < "$GH_CALLS"))"
fi

# empty-required-checks-refuse: empty ruleset refuses fail-closed with 0 mutations.
: > "$GH_CALLS"
env GH_FIX_RULES='[[]]' bash "$SUT" 42 --reason r --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
err_only="$(cat "$WORK/err")"
if [[ "$rc" -eq 1 ]] && [[ "$err_only" == *"empty or unreadable"* ]] && ! grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  pass "empty-required-checks-refuse"
else
  fail "empty-required-checks-refuse (rc=$rc err=$err_only)"
fi

# malformed-required-checks-refuse: non-array required_status_checks refuses fail-closed with 0 mutations.
: > "$GH_CALLS"
env GH_FIX_RULES='[[{"type":"required_status_checks","parameters":{"required_status_checks":null}}]]' \
    bash "$SUT" 42 --reason r --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
err_only="$(cat "$WORK/err")"
if [[ "$rc" -eq 1 ]] && [[ "$err_only" == *"unparseable ruleset response"* ]] && ! grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  pass "malformed-required-checks-refuse"
else
  fail "malformed-required-checks-refuse (rc=$rc err=$err_only)"
fi

# checks-api-error-fail-closed: rules, check-runs, or status API error fails closed without mutating.
: > "$GH_CALLS"
env GH_FIX_RULES_FAIL=1 bash "$SUT" 42 --reason r --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
if [[ "$rc" -eq 1 ]] && grep -q 'HTTP 500 rules' "$WORK/err" && ! grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  pass "checks-rules-api-error-fail-closed"
else
  fail "checks-rules-api-error-fail-closed (rc=$rc err=$(cat "$WORK/err"))"
fi

# checks-api-fail: check-runs API error fails closed without mutating.
: > "$GH_CALLS"
env GH_FIX_CHECKS_FAIL=1 bash "$SUT" 42 --reason r --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
if [[ "$rc" -eq 1 ]] && grep -q 'HTTP 500 check-runs' "$WORK/err" && ! grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  pass "checks-api-fail"
else
  fail "checks-api-fail (rc=$rc err=$(cat "$WORK/err"))"
fi

# status-api-fail: status API error when integration_id=null check has 0 check-runs fails closed without mutating.
: > "$GH_CALLS"
env GH_FIX_RULES='[[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"cla/check","integration_id":null}]}}]]' \
    GH_FIX_CHECKS='[{"check_runs":[]}]' \
    GH_FIX_STATUS_FAIL=1 \
    bash "$SUT" 42 --reason r --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
if [[ "$rc" -eq 1 ]] && grep -q 'HTTP 500 status' "$WORK/err" && ! grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  pass "status-api-fail"
else
  fail "status-api-fail (rc=$rc err=$(cat "$WORK/err"))"
fi

# status-failing: integration_id=null commit status failure refuses without mutating.
: > "$GH_CALLS"
env GH_FIX_RULES='[[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"cla/check","integration_id":null}]}}]]' \
    GH_FIX_CHECKS='[{"check_runs":[]}]' \
    GH_FIX_STATUS='[{"statuses":[{"context":"cla/check","state":"failure","id":2}]}]' \
    bash "$SUT" 42 --reason r --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
err_only="$(cat "$WORK/err")"
if [[ "$rc" -eq 1 ]] && [[ "$err_only" == *"cla/check: FAILED"* ]] && ! grep -q 'enqueuePullRequest' "$GH_CALLS"; then
  pass "status-failing"
else
  fail "status-failing (rc=$rc err=$err_only)"
fi

# status-lazy-skip: integration_id=null context already satisfied by a matching check-run skips /status fetch.
: > "$GH_CALLS"
env GH_FIX_RULES='[[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"test","integration_id":null}]}}]]' \
    GH_FIX_CHECKS='[{"check_runs":[{"id":101,"name":"test","head_sha":"__SHA__","status":"completed","conclusion":"success","app":{"id":15368},"check_suite":{"id":500}}]}]' \
    bash "$SUT" 42 --reason r --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
if [[ "$rc" -eq 0 ]] && grep -q 'jumped PR #42' "$WORK/out" && ! grep -q '/status' "$GH_CALLS"; then
  pass "status-lazy-skip"
else
  fail "status-lazy-skip (rc=$rc out=$(cat "$WORK/out") err=$(cat "$WORK/err") calls=$(tr '\n' '|' < "$GH_CALLS"))"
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

# graphql-combined-stdout-stderr: JSON on stdout + trailing gh stderr extracts clean .errors[].message, not raw JSON.
: > "$GH_CALLS"
env GH_FIX_MUTFAIL=1 \
    GH_FIX_MUT_OUT='{"data":{"enqueuePullRequest":null},"errors":[{"message":"Pull request is already queued"}]}' \
    GH_FIX_MUT_ERR='gh: Pull request is already queued (enqueuePullRequest)' \
    bash "$SUT" 42 --reason r --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc=$?
err_only="$(cat "$WORK/err")"
if [[ "$rc" -eq 1 ]] && [[ "$err_only" == *"rejected: Pull request is already queued"* ]] \
   && [[ "$err_only" != *'{"data":'* ]] && [[ "$err_only" != *'(enqueuePullRequest)'* ]]; then
  pass "graphql-combined-stdout-stderr"
else
  fail "graphql-combined-stdout-stderr (rc=$rc err=$err_only)"
fi

# sanitize-unicode-c1-and-bad-list: C1 (\xc2\x9b, \xc2\x85) and U+2028/U+2029 stripped in GraphQL err and required-check context name.
c1_csi=$'\xc2\x9b'
c1_nel=$'\xc2\x85'
u_ls=$'\xe2\x80\xa8'
u_ps=$'\xe2\x80\xa9'
: > "$GH_CALLS"
gql_c1_payload="$(jq -cn --arg m "bad${c1_csi}[31m${c1_nel}${u_ls}${u_ps}msg" '{errors:[{message:$m}]}')"
env GH_FIX_MUTFAIL=1 GH_FIX_MUT_OUT="$gql_c1_payload" \
    bash "$SUT" 42 --reason r --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc1=$?
err_gql="$(cat "$WORK/err")"
: > "$GH_CALLS"
dirty_ctx="ctx${c1_csi}${c1_nel}${u_ls}${u_ps}"$'\x1b[31m\n'"name"
dirty_rules="$(jq -cn --arg c "$dirty_ctx" '[[{type:"required_status_checks",parameters:{required_status_checks:[{context:$c,integration_id:15368}]}}]]')"
env GH_FIX_RULES="$dirty_rules" GH_FIX_CHECKS='[{"check_runs":[]}]' \
    bash "$SUT" 42 --reason r --yes </dev/null >"$WORK/out" 2>"$WORK/err"; rc2=$?
err_bad="$(cat "$WORK/err")"
bad_lines="$(wc -l < "$WORK/err" | tr -d '[:space:]')"
if [[ "$rc1" -eq 1 && "$rc2" -eq 1 && "$bad_lines" -eq 1 \
      && "$err_gql" == *"rejected: bad[31mmsg"* \
      && "$err_bad" == *"ctx[31m name: ABSENT"* \
      && "$err_gql" != *"$c1_csi"* && "$err_gql" != *"$c1_nel"* && "$err_gql" != *"$u_ls"* && "$err_gql" != *"$u_ps"* \
      && "$err_bad" != *"$c1_csi"* && "$err_bad" != *"$c1_nel"* && "$err_bad" != *"$u_ls"* && "$err_bad" != *"$u_ps"* ]]; then
  pass "sanitize-unicode-c1-and-bad-list"
else
  fail "sanitize-unicode-c1-and-bad-list (rc1=$rc1 rc2=$rc2 lines=$bad_lines err_gql=$err_gql err_bad=$err_bad)"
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

# mutation must carry expectedHeadOid == the SECOND (post-confirm) probed head (raw -f bound):
: > "$GH_CALLS"
env GH_FIX_HEAD=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
    GH_FIX_HEAD2=cccccccccccccccccccccccccccccccccccccccc \
    bash "$SUT" 42 --reason r --yes </dev/null >/dev/null 2>&1
if grep -q -- '-f oid=cccccccccccccccccccccccccccccccccccccccc' "$GH_CALLS" \
   && ! grep -q -- '-f oid=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb' "$GH_CALLS" \
   && ! grep -q -- '-F oid=' "$GH_CALLS"; then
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

# gh stub refusal log must be empty (no unexpected/unmodeled gh argvs in the entire suite):
if [[ -s "$GH_REFUSALS" ]]; then
  fail "gh-stub-refusal-log-empty ($(tr '\n' '|' < "$GH_REFUSALS"))"
else
  pass "gh-stub-refusal-log-empty"
fi

printf 'merge-queue-jump.test.sh: %d passed, %d failed\n' "$passes" "$fails"
[[ "$fails" -eq 0 ]] || { printf 'FAILED rows:\n' >&2; printf '  %s\n' "${FAILED[@]}" >&2; exit 1; }
[[ "$passes" -ge 46 ]] || { printf '[FATAL] pass floor: %d < 46\n' "$passes" >&2; exit 1; }
