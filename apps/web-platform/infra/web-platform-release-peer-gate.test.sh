#!/usr/bin/env bash
#
# Assertion pin for the `Verify peer deploy completion` step in
# .github/workflows/web-platform-release.yml (#8743, plan
# 2026-10-19-fix-web2-plugin-mount-fchmodat2 Phase 3 / Guard 1 / AC5).
#
# The step is the fail-closed gate that delivers a `deploy-peer` host's ASYNC
# verdict into the release run result: it polls the same
# deploy.soleur.ai/hooks/deploy-status endpoint on the same STATUS_POLL_*
# budget and requires every EXPECTED peer — WEB_HOST_PRIVATE_IPS minus the
# 10.0.1.10 deploy. ingress host — to report .peers["<ip>"].exit_code == 0
# with .tag == v$VERSION. The assertions below pin, against the extracted step
# block (never the whole file, so a token elsewhere cannot produce a green
# read):
#   * the step exists and sits AFTER `Verify deploy script completion`;
#   * the expected-peer derivation reads "$WEB_HOST_PRIVATE_IPS" and subtracts
#     exactly the 10.0.1.10 ingress literal — no other 10.0.1.* literal may
#     appear (a hardcoded peer IP means the list stopped deriving);
#   * the jq field paths consumed: .peers → .[$ip] → .exit_code / .tag /
#     .error / .reason, plus the object-shape guard on the slot;
#   * the sanctioned async-poll contract: -1/-2/-3/-99 keep polling,
#     exit_code==0 on a stale tag keeps polling, everything else exits 1;
#   * the FAIL-CLOSED arms (::error::peer … + exit 1, and the budget-exhausted
#     "did not report completion" red) — a warn-only arm reproduces the exact
#     silent-failure class this gate exists to kill (CTO ruling 2026-10-19).
#   * the terminal slot-error arm (#14081 PR 2a, Guard 3): the single
#     `case "$PEER_ERROR" in` block's exit-1 arm patterns, awk-extracted from
#     non-comment lines, are exactly {unsigned, ca_missing} — `tls_error` and
#     every other transport class keep polling;
#   * the budget-exhausted arm names web-1's last deploy reason
#     (`web-1 deploy reason at budget`) BEFORE the per-peer lines;
#   * the deploy job warns `::warning::peer fan-out degraded on web-1` when
#     web-1 reports ok_peer_fanout_degraded (deploy-job block pin).
#
# Scope boundary: the VALUE of WEB_HOST_PRIVATE_IPS is bound to var.web_hosts
# by web-hosts-fanout-parity.test.sh — this suite does not re-assert that.
# What it pins is (a) that exactly ONE env-shaped declaration exists in the
# file and sits at job-env indentation (a second copy desyncs the expected-peer
# derivation and also breaks cutover-inngest-workflow.test.sh's dedup-less
# CANON_RELEASE extraction), and (b) that the step derives from it.
#
# A self-test block re-invokes this suite on mutated workflow copies through
# the PRG_WORKFLOW seam and requires each RED row to be red for its NAMED
# reason (the Guard-1 mutation matrix). A row that does not LAND is a harness
# failure, never a pass.
#
# Run: bash apps/web-platform/infra/web-platform-release-peer-gate.test.sh
# Registered in .github/workflows/infra-validation.yml (filesystem registration:
# presence under apps/web-platform/infra/**.test.sh is the roster).

set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# PRG_* are seams of the SUITE (the self-test rows below feed mutated copies through them).
WORKFLOW="${PRG_WORKFLOW:-${DIR}/../../../.github/workflows/web-platform-release.yml}"

passes=0
fails=0
checks=0
pass() { passes=$((passes + 1)); }
fail() { fails=$((fails + 1)); echo "FAIL: $1" >&2; }

[ -f "$WORKFLOW" ] || { echo "FAIL: workflow not found at $WORKFLOW" >&2; exit 1; }

# --- The step block, extracted by step-name: from `- name: Verify peer deploy
# completion` through the next same-indent `- name:` (or EOF). The step lives in
# its own `verify-peer-deploy` job (needs: [resolve-target, deploy], own 90m
# ceiling) since the review round — the job-level pins below bind that. ---
STEP="$(awk '
  /^      - name: Verify peer deploy completion$/ {in_step=1}
  in_step && /^      - name: / && $0 !~ /Verify peer deploy completion/ {in_step=0}
  in_step {print}
' "$WORKFLOW")"

# --- The JOB block: from `  verify-peer-deploy:` through the next job key. ---
JOB="$(awk '
  /^  verify-peer-deploy:$/ {in_job=1}
  in_job && /^  [a-z]/ && $0 !~ /^  verify-peer-deploy:/ {in_job=0}
  in_job {print}
' "$WORKFLOW")"
assert_job() { # assert_job <name> <fixed string that must appear in the job block>
  checks=$((checks + 1))
  if grep -qF -- "$2" <<<"$JOB"; then pass; else fail "$1 (missing from the verify-peer-deploy job: $2)"; fi
}

# --- The DEPLOY job block: from `  deploy:` through the next job key. The
# fan-out-degraded warning lives in its status poll (#14081 PR 2a, CTO C2c) —
# assert_job above reads only the verify-peer-deploy job, so this sibling binds
# the deploy job by the same job-key extraction. ---
DEPLOY_JOB="$(awk '
  /^  deploy:$/ {in_job=1; next}
  in_job && /^  [a-z]/ {in_job=0}
  in_job {print}
' "$WORKFLOW")"
assert_deploy_job() { # assert_deploy_job <name> <fixed string that must appear in the deploy job block>
  checks=$((checks + 1))
  if grep -qF -- "$2" <<<"$DEPLOY_JOB"; then pass; else fail "$1 (missing from the deploy job: $2)"; fi
}

assert_step() { # assert_step <name> <fixed string that must appear in the step block>
  checks=$((checks + 1))
  if grep -qF -- "$2" <<<"$STEP"; then pass; else fail "$1 (missing from the Verify peer deploy completion step: $2)"; fi
}
assert_step_re() { # assert_step_re <name> <ERE that must match the step block>
  checks=$((checks + 1))
  if grep -qE -- "$2" <<<"$STEP"; then pass; else fail "$1 (missing from the Verify peer deploy completion step: /$2/)"; fi
}

# --- File-level pins -------------------------------------------------------

checks=$((checks + 1))
if [ -n "$STEP" ]; then pass
else fail "step 'Verify peer deploy completion' not found in $WORKFLOW (empty extraction — renamed or deleted)"; fi

# Exactly TWO env-shaped declarations in the file, byte-identical: the canonical
# copy in the `deploy` job env (feeds the `peers:` webhook payload) and the
# `verify-peer-deploy` job env (feeds this step's expected-peer derivation) —
# a job's env does not cross the job boundary, so the split is required. A THIRD
# copy would desync again, and two copies with different values split the gate
# from the fan-out.
checks=$((checks + 1))
copies="$(grep -cE 'WEB_HOST_PRIVATE_IPS:[[:space:]]*"' "$WORKFLOW" || true)"
if [ "$copies" -eq 2 ]; then pass
else fail "expected exactly 2 WEB_HOST_PRIVATE_IPS declarations in web-platform-release.yml (deploy job + verify-peer-deploy job), found $copies"; fi

checks=$((checks + 1))
distinct="$(grep -oE 'WEB_HOST_PRIVATE_IPS:[[:space:]]*"[^"]+"' "$WORKFLOW" | sort -u | wc -l)"
if [ "$distinct" -eq 1 ]; then pass
else fail "the $copies WEB_HOST_PRIVATE_IPS declarations disagree — the fan-out set and the peer-gate expectation must be the SAME literal"; fi

# Both declarations must sit at JOB-env indentation (6 spaces). A step-level
# re-declaration would shadow for one step only.
checks=$((checks + 1))
if [ "$(grep -cE '^      WEB_HOST_PRIVATE_IPS:[[:space:]]*"' "$WORKFLOW")" -eq 2 ]; then pass
else fail "WEB_HOST_PRIVATE_IPS is not declared at job-env indentation in both jobs — the peer gate must inherit it from the verify-peer-deploy job's env"; fi

# --- Job-level pins: the gate is its own job (own ceiling, needs deploy, and
# gated on deploy's `superseded` output — a superseded deploy is GREEN having
# shipped nothing, so its peers must never be polled). ---
assert_job "verify-peer-deploy job exists" 'verify-peer-deploy:'
assert_job "needs deploy" 'needs: [resolve-target, deploy]'
assert_job "own 90m ceiling" 'timeout-minutes: 90'
assert_job "superseded gate (job level)" "needs.deploy.outputs.superseded != 'true'"

# The superseded signal crosses the job boundary as a deploy job OUTPUT — the
# step-level pin it replaced is gone, so pin the publishing side: the deploy
# job must declare `outputs.superseded` off `steps.ordering`.
checks=$((checks + 1))
if grep -qF 'superseded: ${{ steps.ordering.outputs.superseded }}' "$WORKFLOW"; then pass
else fail "deploy job must publish 'superseded' as a job output (steps.ordering.outputs.superseded) — the verify-peer-deploy gate reads needs.deploy.outputs.superseded"; fi

# Ordering: the gate must poll AFTER `Verify deploy script completion` — the
# peer's deploy starts when web-1's ends, so polling earlier can only burn
# budget on the pre-fan-out state.
checks=$((checks + 1))
script_ln="$(grep -nF -- '- name: Verify deploy script completion' "$WORKFLOW" | head -1 | cut -d: -f1)"
peer_ln="$(grep -nF -- '- name: Verify peer deploy completion' "$WORKFLOW" | head -1 | cut -d: -f1)"
if [ -n "$script_ln" ] && [ -n "$peer_ln" ] && [ "$peer_ln" -gt "$script_ln" ]; then pass
else fail "ordering: 'Verify peer deploy completion' (line ${peer_ln:-absent}) must follow 'Verify deploy script completion' (line ${script_ln:-absent})"; fi

# --- Step-level pins -------------------------------------------------------

assert_step "expected-peer derivation reads the shared env" '"$WEB_HOST_PRIVATE_IPS"'
assert_step "ingress exclusion" "grep -vxF '10.0.1.10'"

# Anti-hardcode: the only 10.0.1.* literal allowed inside the step is the
# ingress IP it subtracts. Any second literal is a hardcoded peer.
checks=$((checks + 1))
ip_literals="$(grep -oE '10\.0\.1\.[0-9]+' <<<"$STEP" | sort -u | paste -sd, - || true)"
if [ "$ip_literals" = "10.0.1.10" ]; then pass
else fail "expected-peer derivation: the step may contain exactly one 10.0.1.* literal (the 10.0.1.10 ingress exclusion); found [$ip_literals] — a hardcoded peer IP means the list no longer derives from WEB_HOST_PRIVATE_IPS"; fi

# The jq field paths the step consumes (the .peers["<ip>"] contract of
# cat-deploy-state.sh's merge): slot extraction, then per-slot fields.
assert_step "jq .peers map read" '.peers |'
assert_step "jq per-IP slot read" '.[$ip]'
assert_step "jq --arg ip binding" '--arg ip'
assert_step "jq slot shape guard" 'type == "object"'
assert_step "jq .error slot consumed" '.error // ""'
assert_step "jq .exit_code slot consumed" '.exit_code // -99'
assert_step "jq .tag slot consumed" '.tag // ""'
assert_step "jq .reason slot consumed" '.reason // "unknown"'

# Same endpoint, same budget as the sibling step.
assert_step "polls the deploy-status endpoint" 'https://deploy.soleur.ai/hooks/deploy-status'
assert_step "polls on the shared STATUS budget" 'seq 1 "$STATUS_POLL_MAX_ATTEMPTS"'
assert_step "poll interval" 'sleep "$STATUS_POLL_INTERVAL_S"'

# The async-poll contract: in-flight / no-prior / corrupt / verdict-absent are
# NEVER terminal; a peer exit 0 on an older tag keeps polling; only a non-zero
# exit or an error slot fails — and the failure is CLOSED (::error:: + exit 1).
assert_step "sanctioned async-poll sentinels" '-1|-2|-3|-99)'
assert_step "pass requires the peer's tag to be this release" '= "v$VERSION"'
assert_step "fail-closed peer annotation" '::error::peer '
assert_step "budget-exhaustion annotation" 'did not report completion for v$VERSION'
assert_step "terminal exit" 'exit 1'
assert_step "vacuous-green single-host arm" 'no expected peers'

# --- Guard 3 (#14081 PR 2a): the terminal slot-error arm. Awk-extract, from
# NON-COMMENT step lines, the arm patterns of the `case "$PEER_ERROR" in` block
# whose body reaches `exit 1`, split on `|`, and require the set to be exactly
# {ca_missing, unsigned}. `unsigned` and `ca_missing` cannot heal inside the
# poll budget (credential / pinned-CA defects); `tls_error` and the other
# transport classes must keep polling (CTO C8) — so a pattern added to, or
# dropped from, the terminal arm is red here. Not an awk line range: the block
# is walked as a state machine so a comment cannot open or close it. ---
checks=$((checks + 1))
peer_error_cases="$(grep -vE '^[[:space:]]*#' <<<"$STEP" | grep -cF 'case "$PEER_ERROR" in' || true)"
if [ "$peer_error_cases" -eq 1 ]; then pass
else fail "expected exactly one non-comment 'case \"\$PEER_ERROR\" in' block in the step, found $peer_error_cases"; fi

checks=$((checks + 1))
terminal_arms="$(awk '
  /^[[:space:]]*#/ {next}
  index($0, "case \"$PEER_ERROR\" in") {in_case=1; arm=""; next}
  !in_case {next}
  /^[[:space:]]*esac([[:space:]]|;|$)/ {in_case=0; arm=""; next}
  match($0, /^[[:space:]]*[A-Za-z0-9_*|"\047.-]+\)/) {
    arm=substr($0, RSTART, RLENGTH - 1); sub(/^[[:space:]]*/, "", arm)
  }
  arm != "" && /(^|[[:space:];])exit 1([[:space:];]|$)/ {print arm}
' <<<"$STEP" | tr '|' '\n' | tr -d "\"'" | grep . | sort -u | paste -sd, - || true)"
if [ "$terminal_arms" = "ca_missing,unsigned" ]; then pass
else fail "terminal arm set [$terminal_arms] — expected exactly [ca_missing,unsigned] in the case \"\$PEER_ERROR\" exit-1 arm (unsigned and ca_missing are terminal; tls_error and every transport class keep polling)"; fi

# The budget-exhausted arm names web-1's last deploy reason, BEFORE the per-peer
# "did not report completion" lines (which budget-arm-neutered pins unchanged).
assert_step "budget arm names web-1's last deploy reason" '::error::web-1 deploy reason at budget: ${LAST_REASON:-none}'
assert_step "LAST_REASON stripped to the token alphabet" 'LAST_REASON="${LAST_REASON//[^A-Za-z0-9._ -]/}"'
checks=$((checks + 1))
reason_ln="$(grep -nF 'web-1 deploy reason at budget' <<<"$STEP" | head -1 | cut -d: -f1)"
perpeer_ln="$(grep -nF 'did not report completion for v$VERSION' <<<"$STEP" | tail -1 | cut -d: -f1)"
if [ -n "$reason_ln" ] && [ -n "$perpeer_ln" ] && [ "$reason_ln" -lt "$perpeer_ln" ]; then pass
else fail "budget arm order: 'web-1 deploy reason at budget' (line ${reason_ln:-absent}) must precede the per-peer 'did not report completion' line (line ${perpeer_ln:-absent})"; fi

# The deploy job warns as soon as web-1 reports ok_peer_fanout_degraded.
assert_deploy_job "deploy job warns on a degraded fan-out" '::warning::peer fan-out degraded on web-1 (reason=ok_peer_fanout_degraded)'
assert_deploy_job "degraded warning keyed on REASON" '[ "$REASON" = "ok_peer_fanout_degraded" ]'

# Vacuity floor: deleting rows must not read as a pass. Direct printf + exit 1,
# NEVER through fail() (ADR-193): a floor enforced through the machinery it
# detects cannot witness that machinery neutered — this is the shape
# scripts/guard-vacuity-floor.test.sh scores FIRES.
if [[ "$checks" -lt 20 ]]; then
  printf 'FAIL: vacuity floor: only %s assertions ran (expected >= 20) — the step extraction or assertion helpers lost rows\n' "$checks" >&2
  exit 1
fi

# --- Self-test: the pins above must go RED on the edits they exist to catch.
# Each mutant is a COPY of the real workflow fed through the PRG_WORKFLOW seam;
# the suite re-invokes itself with PRG_SELFTEST=1 so rows cannot recurse. ---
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
if [ -z "${PRG_SELFTEST:-}" ]; then
  MUT="$(mktemp -d "${TMPDIR:-/var/tmp}/prg-mut.XXXXXXXX")" || { echo "FAIL: mktemp for the self-test" >&2; exit 2; }
  assert_fixture_dir "$MUT"
  trap 'rm -rf "$MUT"' EXIT
  # prg_row <name> <expect red|green> <sed-script> [<message the RED run must print>]
  rows_run=0
  prg_row() {
    local name="$1" expect="$2" script="$3" want="${4:-}" rc
    rows_run=$((rows_run + 1))
    assert_fixture_dir "$MUT"
    cp "$WORKFLOW" "$MUT/wf.yml" || { fail "self-test $name: could not copy the workflow"; return; }
    cp "$MUT/wf.yml" "$MUT/pristine"
    sed -E -i "$script" "$MUT/wf.yml"
    if cmp -s "$MUT/wf.yml" "$MUT/pristine"; then fail "self-test $name: the mutation did not land"; return; fi
    PRG_SELFTEST=1 PRG_WORKFLOW="$MUT/wf.yml" \
      bash "${BASH_SOURCE[0]}" > "$MUT/out" 2>&1
    rc=$?
    # A RED row must be red for the reason it names: a harness fault also exits non-zero.
    if [ "$expect" = red ] && [ "$rc" -ne 0 ] && [ -n "$want" ] && ! grep -qF -- "$want" "$MUT/out"; then
      fail "self-test $name: red, but not for the named reason [$want] ($(head -c 200 "$MUT/out" | tr '\n' ' '))"
    elif { [ "$expect" = red ] && [ "$rc" -ne 0 ]; } || { [ "$expect" = green ] && [ "$rc" -eq 0 ]; }; then pass
    else fail "self-test $name: expected $expect, the suite exited $rc ($(head -c 200 "$MUT/out" | tr '\n' ' '))"; fi
  }
  # M1: the gate renamed — the step extraction must empty, never silently match nothing.
  prg_row "step-renamed" red 's/Verify peer deploy completion/Verify peer verdict/' 'not found'
  # M2: the .peers map renamed — the jq-path pin must catch it.
  prg_row "peers-path-renamed" red 's/\.peers \|/.peer_status |/' '.peers'
  # M3: the ingress subtraction removed — the expected set would silently become the whole fleet.
  prg_row "ingress-exclusion-removed" red "s/grep -vxF '10\\.0\\.1\\.10'/cat/" '10.0.1.10'
  # M4: the verdict demoted to a warning — the fail-open class the gate exists to kill.
  prg_row "fail-open" red 's/::error::peer /::warning::peer /g' '::error::peer'
  # M5: the budget-exhaustion arm reworded away.
  prg_row "budget-arm-neutered" red 's/did not report completion/reported completion/' 'did not report completion'
  # M6: the sanctioned sentinels narrowed — -2/-3 would become terminal-fail.
  prg_row "sentinels-narrowed" red 's/-1\|-2\|-3\|-99\)/-1|-99)/' '-1|-2|-3|-99)'
  # M7: an unpinned log string may change freely — GREEN control.
  prg_row "unpinned-text" green 's/endpoint not ready/endpoint warming/'
  # M8-M11 (#14081 PR 2a, Guard 3). prg_row runs `sed -E`, so a literal `|` or
  # `)` in the PATTERN is escaped; the replacement side takes them bare.
  # M8: ca_missing dropped from the terminal arm — a pinned-CA defect would poll the whole budget.
  prg_row "ca_missing-dropped" red 's/unsigned\|ca_missing\)/unsigned)/' 'terminal arm set [unsigned]'
  # M9: tls_error made terminal — a transient handshake failure would burn a good release.
  prg_row "tls_error-made-terminal" red 's/unsigned\|ca_missing\)/unsigned|ca_missing|tls_error)/' 'terminal arm set [ca_missing,tls_error,unsigned]'
  # M10: the budget arm stops naming web-1's last deploy reason.
  prg_row "budget-reason-dropped" red 's/web-1 deploy reason at budget/web-1 reason/' 'web-1 deploy reason at budget'
  # M11: the deploy-job degraded-fan-out warning demoted to a notice.
  prg_row "degraded-warning-dropped" red 's/::warning::peer fan-out degraded/::notice::peer fan-out degraded/' '::warning::peer fan-out degraded on web-1'
  # The self-test's own floor: deleting rows must not read as a pass.
  [ "$rows_run" -eq 11 ] || fail "self-test: $rows_run rows ran, expected exactly 11 — a row was deleted or added without restating the floor"
fi

total=$((passes + fails))
echo "web-platform-release-peer-gate: ${passes} passed, ${fails} failed (${total} assertions)"
[ "$fails" -eq 0 ]
