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
#     web-1 reports ok_peer_fanout_degraded, worded per CTO D4 (pinned on the
#     NON-COMMENT lines of `Verify deploy script completion`, exactly once);
#   * CTO D1-D3, BEHAVIOURALLY: both poll steps' `run: |` bodies execute
#     against a stub curl serving scripted deploy-status bodies — the budget
#     line names each peer's last state (D1), a DEADLINE_S wall clock breaks
#     both loops to their exit-1 arm (D2), and 6 consecutive degraded polls
#     with no peer still deploying stop the peer poll early, exit 1 (D3).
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

# code_only: blank every full-line `#` comment (line numbers are preserved, so
# ordering checks still compare real positions) and drop a trailing ` # …`
# comment. A pin read through this cannot be satisfied by a comment.
code_only() {
  awk '/^[[:space:]]*#/ {print ""; next} {sub(/[[:space:]]#[[:space:]].*$/, ""); print}'
}

# The deploy job's `Verify deploy script completion` step — the degraded-fan-out
# warning's home. assert_deploy_job reads only its NON-COMMENT lines and
# requires the string exactly once (a duplicate is as wrong as an absence).
SCRIPT_STEP="$(awk '
  /^      - name: Verify deploy script completion$/ {in_step=1; print; next}
  in_step && /^      - name: / {in_step=0}
  in_step {print}
' <<<"$DEPLOY_JOB")"
SCRIPT_STEP_CODE="$(code_only <<<"$SCRIPT_STEP")"
assert_deploy_job() { # assert_deploy_job <name> <fixed string that must appear exactly once in the step's code>
  local n
  checks=$((checks + 1))
  n="$(grep -cF -- "$2" <<<"$SCRIPT_STEP_CODE" || true)"
  if [ "$n" -eq 1 ]; then pass
  else fail "$1 (expected exactly one non-comment occurrence in the deploy job's Verify deploy script completion step, found $n: $2)"; fi
}

assert_step() { # assert_step <name> <fixed string that must appear in the step block>
  checks=$((checks + 1))
  if grep -qF -- "$2" <<<"$STEP"; then pass; else fail "$1 (missing from the Verify peer deploy completion step: $2)"; fi
}
assert_step_re() { # assert_step_re <name> <ERE that must match the step block>
  checks=$((checks + 1))
  if grep -qE -- "$2" <<<"$STEP"; then pass; else fail "$1 (missing from the Verify peer deploy completion step: /$2/)"; fi
}
STEP_CODE="$(code_only <<<"$STEP")"
assert_step_code_once() { # assert_step_code_once <name> <fixed string that must appear exactly once in the step's code>
  local n
  checks=$((checks + 1))
  n="$(grep -cF -- "$2" <<<"$STEP_CODE" || true)"
  if [ "$n" -eq 1 ]; then pass
  else fail "$1 (expected exactly one non-comment occurrence in the Verify peer deploy completion step, found $n: $2)"; fi
}

# first_poll_stmt <code-only block>: the first non-blank line after the block's
# single status-poll `for` header, whitespace-trimmed; prints the header count
# on the first line so a second loop cannot hide behind the first.
first_poll_stmt() {
  awk '
    index($0, "for i in $(seq 1 \"$STATUS_POLL_MAX_ATTEMPTS\"); do") {hdr++; want=1; next}
    want && NF {sub(/^[[:space:]]+/, ""); sub(/[[:space:]]+$/, ""); first=first $0 "\n"; want=0}
    END {printf "%d\n%s", hdr, first}
  '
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
  arm != "" && /(^|[[:space:];])exit [1-9][0-9]*([[:space:];]|$)/ {print arm}
' <<<"$STEP" | tr '|' '\n' | tr -d "\"'" | grep . | sort -u | paste -sd, - || true)"
if [ "$terminal_arms" = "ca_missing,unsigned" ]; then pass
else fail "terminal arm set [$terminal_arms] — expected exactly [ca_missing,unsigned] in the case \"\$PEER_ERROR\" exit-1 arm (unsigned and ca_missing are terminal; tls_error and every transport class keep polling)"; fi

# The budget-exhausted arm names web-1's last deploy reason, BEFORE the per-peer
# "did not report completion" lines (which budget-arm-neutered pins unchanged).
# Read from NON-COMMENT lines only, each exactly once: a comment quoting the
# string cannot satisfy these pins (pattern-recognition finding).
assert_step_code_once "budget arm names web-1's last deploy reason" '::error::web-1 deploy reason at budget: ${LAST_REASON:-none}'
assert_step_code_once "LAST_REASON stripped to the token alphabet" 'LAST_REASON="${LAST_REASON//[^A-Za-z0-9._ -]/}"'
checks=$((checks + 1))
reason_n="$(grep -cF 'web-1 deploy reason at budget' <<<"$STEP_CODE" || true)"
reason_ln="$(grep -nF 'web-1 deploy reason at budget' <<<"$STEP_CODE" | head -1 | cut -d: -f1)"
perpeer_ln="$(grep -nF 'did not report completion for v$VERSION' <<<"$STEP_CODE" | tail -1 | cut -d: -f1)"
if [ "$reason_n" -eq 1 ] && [ -n "$reason_ln" ] && [ -n "$perpeer_ln" ] && [ "$reason_ln" -lt "$perpeer_ln" ]; then pass
else fail "budget arm order: exactly one non-comment 'web-1 deploy reason at budget' (found $reason_n, line ${reason_ln:-absent}) must precede the per-peer 'did not report completion' line (line ${perpeer_ln:-absent})"; fi

# The deploy job warns as soon as web-1 reports ok_peer_fanout_degraded, and the
# warning says what verify-peer-deploy will now do (CTO D4).
checks=$((checks + 1))
if [ -n "$SCRIPT_STEP" ]; then pass
else fail "step 'Verify deploy script completion' not found in the deploy job (empty extraction)"; fi
assert_deploy_job "deploy job warns on a degraded fan-out" '::warning::peer fan-out degraded on web-1 (reason=ok_peer_fanout_degraded)'
assert_deploy_job "degraded warning keyed on REASON" '[ "$REASON" = "ok_peer_fanout_degraded" ]'
assert_deploy_job "degraded warning names the fail-closed outcome (D4)" '— verify-peer-deploy will fail this release: at the first terminal peer error (ca_missing, unsigned, failed deploy), within ~30–90 s once no accepted peer is still deploying, or at its deadline; see FANOUT: lines (Better Stack, tag ci-deploy)"'
# V-3 (fix round 1): the terminal ca_missing annotation blames web-1's CA, not the peer, and names the one lever.
assert_step_code_once "ca_missing annotation blames web-1's CA file (V-3)" 'web-1 cannot verify peer $PEER_IP (reason=ca_missing) — web-1'"'"'s CA file /etc/soleur/webhook-tls-ca.pem is absent or unreadable; the peer is not at fault.'
assert_step_code_once "ca_missing annotation names the web-1 reinstall lever (V-3)" 'Lever: bump reinstall_generation on terraform_data.webhook_tls_install (web-1)'

# --- D2 (#14081 PR 2a): a wall-clock DEADLINE_S on BOTH status polls. Bound at
# job-env indentation in the deploy and verify-peer-deploy jobs, read as the
# FIRST statement of each poll loop, and the timeout lines print the elapsed
# ${SECONDS}s, not the attempt arithmetic. ---
checks=$((checks + 1))
deadline_envs="$(grep -cE '^      DEADLINE_S: 4800$' "$WORKFLOW" || true)"
if [ "$deadline_envs" -eq 2 ] && grep -qE '^      DEADLINE_S: 4800$' <<<"$JOB" && grep -qE '^      DEADLINE_S: 4800$' <<<"$DEPLOY_JOB"; then pass
else fail "DEADLINE_S: 4800 must be declared at job-env indentation in both the deploy and verify-peer-deploy jobs (found $deadline_envs)"; fi
DEADLINE_STMT='[ "$SECONDS" -ge "$DEADLINE_S" ] && break'
for _blk in peer web1; do
  checks=$((checks + 1))
  if [ "$_blk" = peer ]; then _fp="$(first_poll_stmt <<<"$STEP_CODE")"; else _fp="$(first_poll_stmt <<<"$SCRIPT_STEP_CODE")"; fi
  if [ "$(head -1 <<<"$_fp")" = 1 ] && [ "$(sed -n 2p <<<"$_fp")" = "$DEADLINE_STMT" ]; then pass
  else fail "$_blk poll: the first statement of the single status-poll loop must be the deadline break [$DEADLINE_STMT] (headers=$(head -1 <<<"$_fp"), first=[$(sed -n 2p <<<"$_fp")])"; fi
done
assert_step_code_once "peer budget line prints elapsed seconds and the peer's last state (D1/D2)" 'did not report completion for v$VERSION within ${SECONDS}s (last: ${PEER_LAST_SEEN})'
assert_deploy_job "web-1 timeout line prints elapsed seconds (D2)" '::error::ci-deploy.sh did not report completion for v$VERSION within ${SECONDS}s'

# --- D1: the per-peer last state, stored stripped, re-stripped at the sink. ---
assert_step_code_once "PEER_LAST is an associative array (D1)" 'declare -A PEER_LAST'
assert_step_code_once "curl_rc stripped to [0-9a-z_] (D1)" "| tr -cd '0-9a-z_')"
assert_step_code_once "PEER_LAST re-stripped before the ::error:: sink (D1)" 'PEER_LAST_SEEN="${PEER_LAST_SEEN//[^A-Za-z0-9._ =-]/}"'
# --- D3: the non-convergence stop. ---
assert_step_code_once "degraded streak threshold is 6 polls (D3)" 'DEGRADED_STREAK_MAX=6'
assert_step_code_once "early stop names the non-convergence (D3)" 'the peers cannot converge this run'

# Vacuity floor: deleting rows must not read as a pass. Direct printf + exit 1,
# NEVER through fail() (ADR-193): a floor enforced through the machinery it
# detects cannot witness that machinery neutered — this is the shape
# scripts/guard-vacuity-floor.test.sh scores FIRES.
STATIC_FLOOR=51
if [[ "$checks" -lt "$STATIC_FLOOR" ]]; then
  printf 'FAIL: vacuity floor: only %s static assertions ran (expected >= %s) — the step extraction or assertion helpers lost rows\n' "$checks" "$STATIC_FLOOR" >&2
  exit 1
fi

# A fixture dir must be absolute and real: mktemp -t keeps a RELATIVE TMPDIR
# relative, and git -C or rm -rf on such a path would act on the cwd.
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

# --- Behaviour: run the two poll steps' `run: |` bodies for real, against a
# stub curl that serves a scripted sequence of deploy-status bodies (no
# network, no secrets — the credential values below are synthetic tokens).
# Runs in the top-level suite and in self-test rows that ask for it
# (PRG_BEHAVIOUR=1); the static-only rows skip it to bound the self-test cost.
if [ -z "${PRG_SELFTEST:-}" ] || [ "${PRG_BEHAVIOUR:-}" = 1 ]; then
  BEH="$(mktemp -d -t prg-beh.XXXXXXXX)" || { echo "FAIL: mktemp for the behaviour rows" >&2; exit 2; }
  assert_fixture_dir "$BEH"
  trap '[ -n "${BEH:-}" ] && rm -rf "$BEH"; [ -n "${MUT:-}" ] && rm -rf "$MUT"' EXIT
  mkdir -p "$BEH/bin" "$BEH/fx"
  cat > "$BEH/bin/curl" <<'STUB'
#!/usr/bin/env bash
# Stub: writes the next scripted body to the -o path (body.N, else body.last,
# else nothing = empty body) and prints HTTP 200. Drains the --config stdin.
out=""
while [ $# -gt 0 ]; do case "$1" in -o) out="$2"; shift 2 ;; *) shift ;; esac; done
cat >/dev/null
n=$(( $(cat "$PRG_FX/n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$PRG_FX/n"
f="$PRG_FX/body.$n"; [ -f "$f" ] || f="$PRG_FX/body.last"
if [ -n "$out" ] && [ -f "$f" ]; then cp "$f" "$out"; fi
printf 200
STUB
  chmod +x "$BEH/bin/curl"

  # run_body <step block>: the de-indented `run: |` body; the shared
  # /tmp/status-body path is redirected into the row's fixture dir.
  run_body() {
    awk '
      /^        run: \|$/ {in_run=1; next}
      in_run && NF && match($0, /^ */) && RLENGTH < 10 {in_run=0}
      in_run {sub(/^          /, ""); print}
    ' <<<"$1" | sed 's#/tmp/status-body#"$PRG_STATUS_BODY"#g'
  }
  run_body "$STEP" > "$BEH/peer.sh"
  run_body "$SCRIPT_STEP" > "$BEH/web1.sh"
  for _s in peer web1; do
    checks=$((checks + 1))
    if [ -s "$BEH/$_s.sh" ] && ! grep -qF '${{' "$BEH/$_s.sh" && grep -qF '$PRG_STATUS_BODY' "$BEH/$_s.sh"; then pass
    else fail "behaviour: could not extract a runnable $_s step body (empty, carries a \${{ }} expression, or no status-body path)"; fi
  done

  # The ingress host's IP comes from the step's own exclusion literal, not a new web-1 literal (web-hosts-generic ratchet).
  W1_IP="$(sed -n "s/.*grep -vxF '\([0-9.]*\)'.*/\1/p" "$BEH/peer.sh" | head -n 1)"
  checks=$((checks + 1))
  if [[ "$W1_IP" =~ ^[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+$ ]]; then pass; else fail "behaviour: could not read the ingress exclusion IP from the peer step (got [$W1_IP])"; fi
  STUCK='{"exit_code":0,"tag":"v1.2.3","reason":"ok_peer_fanout_degraded","peers":{"10.0.1.11":{"exit_code":0,"tag":"v1.2.2"}}}'
  RUNNING='{"exit_code":0,"tag":"v1.2.3","reason":"ok_peer_fanout_degraded","peers":{"10.0.1.11":{"exit_code":-1,"tag":"v1.2.3"}}}'
  PEER_OK='{"exit_code":0,"tag":"v1.2.3","reason":"ok","peers":{"10.0.1.11":{"exit_code":0,"tag":"v1.2.3"}}}'
  # beh_run <row> <peer|web1> <body.last or ""> [VAR=value ...]: runs the step
  # body as Actions does (bash -eo pipefail); sets BEH_RC, output in $BEH/<row>.out.
  beh_run() {
    local row="$1" which="$2" last="$3"; shift 3
    mkdir -p "$BEH/fx/$row"
    if [ -n "$last" ]; then printf '%s\n' "$last" > "$BEH/fx/$row/body.last"; fi
    env -i PATH="$BEH/bin:$PATH" HOME="$BEH" PRG_FX="$BEH/fx/$row" PRG_STATUS_BODY="$BEH/fx/$row/status-body" \
      VERSION=1.2.3 WEBHOOK_DEPLOY_SECRET=synthetic-key CF_ACCESS_CLIENT_ID=synthetic-id CF_ACCESS_CLIENT_SECRET=synthetic-secret \
      WEB_HOST_PRIVATE_IPS="$W1_IP",10.0.1.11 STATUS_POLL_MAX_ATTEMPTS=8 STATUS_POLL_INTERVAL_S=0 DEADLINE_S=4800 "$@" \
      bash --noprofile --norc -eo pipefail "$BEH/$which.sh" > "$BEH/$row.out" 2>&1
    BEH_RC=$?
  }
  beh_rc() { # beh_rc <row> <want rc>
    checks=$((checks + 1))
    if [ "$BEH_RC" -eq "$2" ]; then pass
    else fail "behaviour $1: exited $BEH_RC, expected $2 ($(tail -c 300 "$BEH/$1.out" | tr '\n' ' '))"; fi
  }
  beh_has() { # beh_has <row> <fixed string the output must carry>
    checks=$((checks + 1))
    if grep -qF -- "$2" "$BEH/$1.out"; then pass
    else fail "behaviour $1: output lacks [$2] ($(tail -c 300 "$BEH/$1.out" | tr '\n' ' '))"; fi
  }
  beh_lacks() { # beh_lacks <row> <ERE the output must not match>
    checks=$((checks + 1))
    if ! grep -qE -- "$2" "$BEH/$1.out"; then pass
    else fail "behaviour $1: output matches /$2/ ($(grep -m1 -E -- "$2" "$BEH/$1.out" | head -c 200))"; fi
  }

  # Controls: the success bodies DO pass when no deadline is hit — so the
  # deadline rows below go red for the deadline, not for a broken harness.
  beh_run ctl-peer-ok peer "$PEER_OK"; beh_rc ctl-peer-ok 0
  beh_has ctl-peer-ok 'All expected peers reported v1.2.3 deploy completion'
  beh_run ctl-web1-ok web1 '{"exit_code":0,"tag":"v1.2.3","reason":"ok"}'; beh_rc ctl-web1-ok 0

  # D2: DEADLINE_S=0 breaks both loops before the first read, even on a body
  # that would pass; the budget/timeout arm runs and the step exits 1.
  beh_run peer-deadline peer "$PEER_OK" DEADLINE_S=0; beh_rc peer-deadline 1
  beh_has peer-deadline '::error::web-1 deploy reason at budget: none'
  beh_has peer-deadline '::error::peer 10.0.1.11 did not report completion for v1.2.3 within '
  beh_has peer-deadline 's (last: never_read)'
  beh_lacks peer-deadline 'All expected peers reported'
  beh_run web1-deadline web1 '{"exit_code":0,"tag":"v1.2.3","reason":"ok"}' DEADLINE_S=0; beh_rc web1-deadline 1
  beh_has web1-deadline '::error::ci-deploy.sh did not report completion for v1.2.3 within '
  beh_lacks web1-deadline 'completed successfully'

  # D1: the budget line names each peer's last state. A peer stuck on
  # tls_error carries its curl_rc; an injected curl_rc is stripped (no forged
  # annotation line); a peer whose status was never read says never_read.
  beh_run tls-stuck peer '{"exit_code":0,"tag":"v1.2.3","reason":"ok","peers":{"10.0.1.11":{"error":"tls_error","curl_rc":35},"10.0.1.12":{"error":"tls_error","curl_rc":"7\n::error::forged"}}}' \
    WEB_HOST_PRIVATE_IPS="$W1_IP",10.0.1.11,10.0.1.12 STATUS_POLL_MAX_ATTEMPTS=3
  beh_rc tls-stuck 1
  beh_has tls-stuck '::error::peer 10.0.1.11 did not report completion for v1.2.3 within '
  beh_has tls-stuck '(last: error=tls_error curl_rc=35)'
  beh_has tls-stuck '(last: error=tls_error curl_rc=7errorforged)'
  beh_lacks tls-stuck '^::error::forged'
  beh_run never-read peer "" STATUS_POLL_MAX_ATTEMPTS=2; beh_rc never-read 1
  beh_has never-read '::error::peer 10.0.1.11 did not report completion for v1.2.3 within '
  beh_has never-read '(last: never_read)'

  # D3: 6 consecutive degraded polls with no peer at exit_code=-1 stop early
  # (exit 1, before the attempt cap); a peer still deploying (-1) keeps the
  # poll alive to its cap; any non-qualifying poll resets the streak.
  beh_run degraded-stuck peer "$STUCK" STATUS_POLL_MAX_ATTEMPTS=20; beh_rc degraded-stuck 1
  beh_has degraded-stuck 'the peers cannot converge this run'
  beh_has degraded-stuck 'Attempt 6/20: peer 10.0.1.11 last deploy was for v1.2.2'
  beh_lacks degraded-stuck 'Attempt 7/20'
  beh_has degraded-stuck '(last: exit_code=0 tag=v1.2.2)'
  beh_has degraded-stuck '::error::web-1 deploy reason at budget: ok_peer_fanout_degraded'
  beh_run degraded-running peer "$RUNNING" STATUS_POLL_MAX_ATTEMPTS=8; beh_rc degraded-running 1
  beh_has degraded-running 'Attempt 8/8: peer 10.0.1.11 unresolved (exit_code=-1)'
  beh_lacks degraded-running 'cannot converge'
  beh_has degraded-running '(last: exit_code=-1 tag=v1.2.3)'
  mkdir -p "$BEH/fx/degraded-reset"
  for _n in 1 2 3 4 5; do printf '%s\n' "$STUCK" > "$BEH/fx/degraded-reset/body.$_n"; done
  printf '%s\n' "$RUNNING" > "$BEH/fx/degraded-reset/body.6"
  beh_run degraded-reset peer "$STUCK" STATUS_POLL_MAX_ATTEMPTS=11; beh_rc degraded-reset 1
  beh_has degraded-reset 'Attempt 11/11: peer 10.0.1.11 last deploy was for v1.2.2'
  beh_lacks degraded-reset 'cannot converge'

  TOTAL_FLOOR=86
  if [[ "$checks" -lt "$TOTAL_FLOOR" ]]; then
    printf 'FAIL: vacuity floor: only %s assertions ran with behaviour rows (expected >= %s) — a behaviour row was lost\n' "$checks" "$TOTAL_FLOOR" >&2
    exit 1
  fi
fi

# --- Self-test: the pins above must go RED on the edits they exist to catch.
# Each mutant is a COPY of the real workflow fed through the PRG_WORKFLOW seam;
# the suite re-invokes itself with PRG_SELFTEST=1 so rows cannot recurse. ---
if [ -z "${PRG_SELFTEST:-}" ]; then
  MUT="$(mktemp -d -t prg-mut.XXXXXXXX)" || { echo "FAIL: mktemp for the self-test" >&2; exit 2; }
  assert_fixture_dir "$MUT"
  trap '[ -n "${BEH:-}" ] && rm -rf "$BEH"; [ -n "${MUT:-}" ] && rm -rf "$MUT"' EXIT
  # prg_row <name> <expect red|green> <sed-script> [<message the RED run must print>] [beh]
  # A 5th arg `beh` also runs the behaviour rows in the child (PRG_BEHAVIOUR=1).
  rows_run=0
  prg_row() {
    local name="$1" expect="$2" script="$3" want="${4:-}" beh=""
    local rc
    [ "${5:-}" = beh ] && beh=1
    rows_run=$((rows_run + 1))
    assert_fixture_dir "$MUT"
    cp "$WORKFLOW" "$MUT/wf.yml" || { fail "self-test $name: could not copy the workflow"; return; }
    cp "$MUT/wf.yml" "$MUT/pristine"
    sed -E -i "$script" "$MUT/wf.yml"
    if cmp -s "$MUT/wf.yml" "$MUT/pristine"; then fail "self-test $name: the mutation did not land"; return; fi
    PRG_SELFTEST=1 PRG_BEHAVIOUR="$beh" PRG_WORKFLOW="$MUT/wf.yml" \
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
  prg_row "ca_missing-lever-blames-peer" red 's/the peer is not at fault\. Lever: bump reinstall_generation on terraform_data\.webhook_tls_install \(web-1\)/the peer is not deploying. Lever: reinstall the peer/' "ca_missing annotation blames web-1's CA file (V-3)"
  prg_row "ca_missing-dropped" red 's/unsigned\|ca_missing\)/unsigned)/' 'terminal arm set [unsigned]'
  # M9: tls_error made terminal — a transient handshake failure would burn a good release.
  prg_row "tls_error-made-terminal" red 's/unsigned\|ca_missing\)/unsigned|ca_missing|tls_error)/' 'terminal arm set [ca_missing,tls_error,unsigned]'
  # M10: the budget arm stops naming web-1's last deploy reason.
  prg_row "budget-reason-dropped" red 's/web-1 deploy reason at budget/web-1 reason/' 'web-1 deploy reason at budget'
  # M11: the deploy-job degraded-fan-out warning demoted to a notice.
  prg_row "degraded-warning-dropped" red 's/::warning::peer fan-out degraded/::notice::peer fan-out degraded/' '::warning::peer fan-out degraded on web-1'
  # M12-M22 (CTO D1-D4 + pattern-recognition / TD-5 findings, #14081 PR 2a).
  # M12: D4 reverted — the warning goes back to promising a full-budget poll.
  prg_row "d4-wording-reverted" red 's/will fail this release: at the first terminal peer error[^;]*; see FANOUT/will poll its full budget; see FANOUT/' 'degraded warning names the fail-closed outcome (D4)'
  # M13: assert_deploy_job REJECTS — the warning survives only as a comment.
  prg_row "degraded-warning-comment-only" red 's/^( *)(echo "::warning::peer fan-out degraded)/\1# \2/' 'deploy job warns on a degraded fan-out'
  # M14: the budget-reason pin REJECTS a comment-only copy.
  prg_row "budget-reason-comment-only" red 's/^( *)(echo "::error::web-1 deploy reason at budget)/\1# \2/' "budget arm names web-1's last deploy reason"
  # M15: TD-5 — a terminal arm that exits 2 is still terminal (any exit [1-9]) — GREEN.
  prg_row "terminal-arm-exit-2" green '/unsigned\|ca_missing\)/,/;;/s/exit 1/exit 2/'
  # M16/M17: D2 — the deadline break removed from one loop at a time.
  prg_row "peer-deadline-removed" red '/^      - name: Verify peer deploy completion$/,$ s/^( *)\[ "\$SECONDS" -ge "\$DEADLINE_S" \] && break$/\1:/' 'behaviour peer-deadline: exited 0, expected 1' beh
  prg_row "web1-deadline-removed" red '1,/^      - name: Verify peer deploy completion$/ s/^( *)\[ "\$SECONDS" -ge "\$DEADLINE_S" \] && break$/\1:/' 'behaviour web1-deadline: exited 0, expected 1' beh
  # M18/M19: D1 — the last state dropped from the budget line / never recorded for a transport error.
  prg_row "peer-last-dropped" red 's/ \(last: \$\{PEER_LAST_SEEN\}\)//' 'behaviour tls-stuck: output lacks [(last: error=tls_error curl_rc=35)]' beh
  prg_row "transport-last-dropped" red 's/^( *)PEER_LAST\[\$PEER_IP\]="error=/\1: "error=/' 'behaviour tls-stuck: output lacks [(last: error=tls_error curl_rc=35)]' beh
  # M20-M22: D3 — no early stop / the -1 guard dropped / the streak never resets.
  prg_row "degraded-stop-removed" red 's/DEGRADED_STREAK_MAX=6/DEGRADED_STREAK_MAX=999/' 'behaviour degraded-stuck: output lacks [the peers cannot converge this run]' beh
  prg_row "running-guard-dropped" red 's/if \[ "\$PEER_EXIT" = "-1" \]; then PEER_RUNNING=1; fi/:/' 'behaviour degraded-running: output matches /cannot converge/' beh
  prg_row "streak-reset-dropped" red 's/^( *)DEGRADED_STREAK=0$/\1:/' 'behaviour degraded-reset: output matches /cannot converge/' beh
  # The self-test's own floor: deleting rows must not read as a pass.
  [ "$rows_run" -eq 23 ] || fail "self-test: $rows_run rows ran, expected exactly 23 — a row was deleted or added without restating the floor"
fi

total=$((passes + fails))
echo "web-platform-release-peer-gate: ${passes} passed, ${fails} failed (${total} assertions)"
[ "$fails" -eq 0 ]
