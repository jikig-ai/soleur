#!/usr/bin/env bash
# Guard 6 suite for scripts/r2-p4-fence.sh (#13199 P4; plan §Guard Contract, Guard 6; CTO P4-18, P4-25).
#
# PROPERTY. `r2-p4-fence.sh <sub>` runs exactly the commands of one Operator hold, in order, in the
# wrapper's exact launch shape, and nothing else. It stops at the first line outside that step's
# expected set, exits non-zero and prints the step index reached. `--print` prints the same commands
# and runs none. It holds no credential, refuses xtrace and passes the wrapper's own lines through.
#
# ASSEMBLY. Every command the script runs goes through PATH to a fake `gh`, `doppler`, `git`, `date`
# or `sleep` written by this suite, and the wrapper it launches is a fake `scripts/r2-state-move.sh`
# sitting beside a sandbox copy of the script. Each fake records its argv (rendered with the same
# quoting the script's --print uses) and accepts only the (subcommand, argv) tuples modelled for the
# subcommand under test; anything else exits 64 into a refusal log asserted empty after every happy
# run (F4). The script runs under `env -i` with a constructed environment (no inherited git-location
# variable, no real HOME), so no real tool, credential or network is ever reached.
#
# MUTATION MATRIX (plan Guard 6):
#   F1  --print executes one command                       -> fake records a call (row F1.*, mutant M.print)
#   F2  an unexpected line is ignored, the next step runs    -> rows F2.* (mutant M.unexpected)
#   F3  a step's command differs from the --print listing    -> rows F3.* (instrument I.F3)
#   F4  a subcommand spans two holds                        -> fake refusal log (mutant M.span)
#   F5  runs under set -x or with BASH_XTRACEFD set          -> rows F5.* (mutant M.xtrace)
#   F6  unknown subcommand falls through to copy             -> rows F6.* (mutant M.default)
#   F7  a merge-arming command in any subcommand             -> rows F7.*
#   F8  wrapper launched without the env -u prefix            -> row F8.* (mutant M.env)
#   F9  redispatch at an older sha, a sha argument, twice     -> rows F9.* (mutant M.headsha)
# Review round 1 (PR #14137): OW.* (overwrite-prd verify gate UI-2, gated pipe S5, scoped and based
# write-time read Q3/AN-6), AN4.* (idempotent toggles, gh-faithful stub), S6.* (-R on every gh call),
# PERF2.* (per-step timeout), Q1.* (SHARED_COUNT = the wrapper's SHARED_COPY_KEYS), Q5.* (bash
# floor), F9.skew/noid (Q2), F2.* wrapper verdicts (AN-3), TD2.* (fake say bodies = real formats),
# CZ.* (the plan's census grep re-run on the tree; every file in the real CENSUS/GATE or a plan class).
# HARNESS: FH1 happy path per subcommand with the exact call sequence; FH2 a fake that records nothing
# must RED; FH3 runbook parity (section `## P4: the shared state group`); FH4 the print_results floor.
#
# Fixtures are synthesized: prefixes, hashes, lineages and the fake secret values are made up here.
# Mutation seam: R2P4F_SUITE_FENCE points the suite at another copy of the script.
# shellcheck disable=SC2016  # jq/awk programs and fake bodies are single-quoted on purpose
set -euo pipefail

# --- network block -------------------------------------------------------------------------------
if [[ -z "${R2P4F_SUITE_NETBLOCK:-}" ]]; then
  if [[ -x /usr/bin/unshare ]] && /usr/bin/unshare -rn /usr/bin/true 2>/dev/null; then
    exec /usr/bin/unshare -rn /usr/bin/env R2P4F_SUITE_NETBLOCK=unshare /usr/bin/bash "$0" "$@"
  fi
  export R2P4F_SUITE_NETBLOCK=proxy
  export https_proxy=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9
  export all_proxy=http://127.0.0.1:9 ALL_PROXY=http://127.0.0.1:9
fi

# Owning trap installed BEFORE test-helpers.sh is sourced, so the helper composes over it (#8659).
SUITE_ROOT=""
_r2p4f_cleanup() {
  [[ -z "${R2P4F_SUITE_KEEP:-}" && -n "$SUITE_ROOT" && -d "$SUITE_ROOT" ]] || return 0
  assert_fixture_dir "$SUITE_ROOT"
  rm -rf "$SUITE_ROOT"
}
trap _r2p4f_cleanup EXIT

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd -P "$SCRIPT_DIR/../../.." && pwd -P)"
# shellcheck source=/dev/null  # test-helpers.sh, resolved from this file's directory at run time
source "$SCRIPT_DIR/test-helpers.sh"

FENCE="${R2P4F_SUITE_FENCE:-$REPO_ROOT/scripts/r2-p4-fence.sh}"
RUNBOOK="${R2P4F_SUITE_RUNBOOK:-$REPO_ROOT/knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md}"
RUNBOOK_SECTION="## P4: the shared state group"

echo "=== r2-p4-fence.sh (Guard 6) ==="

# --- PRE -----------------------------------------------------------------------------------------
for tool in /usr/bin/jq /usr/bin/awk /usr/bin/sha256sum /usr/bin/env /usr/bin/bash; do
  if [[ -x "$tool" ]]; then echo "  PASS: PRE.tools: $tool present"; PASS=$((PASS + 1))
  else echo "  FAIL: PRE.tools: $tool is missing"; FAIL=$((FAIL + 1)); fi
done
case "$R2P4F_SUITE_NETBLOCK" in
  unshare | proxy) echo "  PASS: PRE.net: real network blocked by $R2P4F_SUITE_NETBLOCK"; PASS=$((PASS + 1)) ;;
  *) echo "  FAIL: PRE.net: no network block"; FAIL=$((FAIL + 1)) ;;
esac
if [[ -f "$FENCE" && -x "$FENCE" ]]; then echo "  PASS: PRE.fence: r2-p4-fence.sh exists and is executable"; PASS=$((PASS + 1))
else echo "  FAIL: PRE.fence: $FENCE missing or not executable"; FAIL=$((FAIL + 1)); fi

SUITE_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/r2p4f.XXXXXX")"
FAKES="$SUITE_ROOT/fakes"
assert_fixture_dir "$FAKES"
mkdir -p "$FAKES/bin" "$SUITE_ROOT/runs" "$SUITE_ROOT/mut"

rand_hex() { od -An -N"$1" -tx1 /dev/urandom | tr -d ' \n'; }

# --- constants (plan ## Operator Holds; the suite's own copy, an independent oracle) --------------
CENSUS=(apply-web-platform-infra.yml apply-deploy-pipeline-fix.yml apply-github-infra.yml
  inngest-provision-rehearsal.yml git-data-rung2-rehearsal.yml cf-lb-overlay.yml key-rotate.yml
  inngest-key-rotate.yml scheduled-terraform-drift.yml)
GATE=("${CENSUS[@]}" apply-sentry-infra.yml apply-rundevoo-infra.yml)
DRIFT=scheduled-terraform-drift.yml
STAGED=(apply-web-platform-infra.yml apply-deploy-pipeline-fix.yml apply-github-infra.yml
  inngest-provision-rehearsal.yml git-data-rung2-rehearsal.yml cf-lb-overlay.yml key-rotate.yml
  inngest-key-rotate.yml)
SUBS=(copy probe-revoked verify overwrite-prd probe-cross teardown-config enable-staged redispatch)
# shellcheck disable=SC2054  # the commas are inside one argv word: the --only-secrets list
BRANCH_RUN=(doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets
  TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY --)
# shellcheck disable=SC2054  # the commas are inside one argv word: the --only-secrets list
PRD_RUN=(doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets
  TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY --)
# shellcheck disable=SC2054  # the commas are inside one argv word: the --only-secrets list
TIA_RUN=(doppler run --no-fallback -p soleur -c prd_terraform --only-secrets AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY --)
WRAP=(/usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4
  /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh)
UTC=(date -u +%Y-%m-%dT%H:%M:%SZ)
REASON="reason=13199-p4-post-window-redispatch"
RUNROWS_JQ='.[]|"\(.databaseId) \(.headSha) \(.createdAt)"'

# Synthesized arguments. Prefixes are 8 alphanumerics, like an R2 key id prefix; none is real.
OLD_TFS="oLdTfs01"; NEW_TFS="nEwTfs01"; OLD_TIA="oLdTia01"; NEW_TIA="nEwTia01"; LRP="lEgRd001"
HEX="$(rand_hex 32)"
NONCE="$(rand_hex 6)"
HEAD_SHA="$(rand_hex 20)"; OLD_HEAD="$(rand_hex 20)"
RECEIPTS=()
for n in 1 2 3 4 5 6 7 8 9; do
  RECEIPTS+=("$n:$(rand_hex 32):$((n + 40)):$(rand_hex 4)-$(rand_hex 2)-$(rand_hex 2)-$(rand_hex 2)-$(rand_hex 6)")
done
SECRET_NEEDLE="FXSYN${NONCE}"
CANARY="R2P4FCANARY${NONCE}"
EMAIL_CANARY="ops-${NONCE}@example.invalid"
TOKEN_CANARY="dp.st.${NONCE}"
# The values the fake `doppler secrets get` returns: R2-shaped (32 / 64 hex), synthesized per run.
IDV="$(rand_hex 16)"; SECV="$(rand_hex 32)"
NEEDLES=("$SECRET_NEEDLE" "$CANARY" "$EMAIL_CANARY" "$TOKEN_CANARY" "$IDV" "$SECV")
SAYLOG="$SUITE_ROOT/saylog"
assert_fixture_dir "$SUITE_ROOT"
: >"$SAYLOG"

# q/render: the quoting the script's --print uses. A word of safe characters prints bare; anything
# else is single-quoted. The fakes record with the same function, so a listing line and a recorded
# call compare as strings.
q() {
  local t="$1"
  if [[ "$t" =~ ^[A-Za-z0-9_./:=,@+%-]+$ ]]; then printf '%s' "$t"
  else printf "'%s'" "${t//\'/\'\\\'\'}"; fi
}
render() { local out="" t; for t in "$@"; do out+="${out:+ }$(q "$t")"; done; printf '%s' "$out"; }

# --- fakes (quoted heredocs; values come from the environment at run time) ------------------------
# write_fakes <dir>: the fake tools under <dir>/bin and the fake wrapper at <dir>/r2-state-move.sh.
write_fakes() {
  local d="$1"
  assert_fixture_dir "$d"
  mkdir -p "$d/bin"
cat >"$d/bin/_common.sh" <<'COMMON'
q() {
  local t="$1"
  if [[ "$t" =~ ^[A-Za-z0-9_./:=,@+%-]+$ ]]; then printf '%s' "$t"
  else printf "'%s'" "${t//\'/\'\\\'\'}"; fi
}
render() { local out="" t; for t in "$@"; do out+="${out:+ }$(q "$t")"; done; printf '%s' "$out"; }
rec() { [[ -n "${R2P4F_NORECORD:-}" ]] && return 0; printf '%s\n' "$(render "$@")" >>"$R2P4F_LOG"; }
refuse() { printf '%s\n' "$(render "$@")" >>"$R2P4F_REFUSALS"; exit 64; }
scn_has() { [[ " ${R2P4F_SCN:-} " == *" $1 "* ]]; }
in_list() { local x="$1" y; shift; for y in "$@"; do [[ "$x" == "$y" ]] && return 0; done; return 1; }
CENSUS=(apply-web-platform-infra.yml apply-deploy-pipeline-fix.yml apply-github-infra.yml
  inngest-provision-rehearsal.yml git-data-rung2-rehearsal.yml cf-lb-overlay.yml key-rotate.yml
  inngest-key-rotate.yml scheduled-terraform-drift.yml)
GATE=("${CENSUS[@]}" apply-sentry-infra.yml apply-rundevoo-infra.yml)
STAGED=("${CENSUS[@]:0:8}")
REDISP=(apply-web-platform-infra.yml apply-deploy-pipeline-fix.yml apply-github-infra.yml
  apply-sentry-infra.yml apply-rundevoo-infra.yml)
WRAP_S="/usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh"
TS="2026-12-14T07:00:00Z"
COMMON

  assert_fixture_dir "$d"  # re-asserted per write: a heredoc body above holds function heads
cat >"$d/bin/gh" <<'GH'
#!/usr/bin/env bash
set -euo pipefail
. "$R2P4F_BIN/_common.sh"
rec gh "$@"
a="$*"; sub="${R2P4F_SUB:-}"
# The host real gh would talk to (S6): HOST of `-R HOST/OWNER/REPO`, else gh api's --hostname, else
# GH_HOST (gh's documented fallback for a host-less repo), else github.com. Recorded per call; a call
# aimed anywhere but github.com is refused.
gh_host="${GH_HOST:-github.com}" prev=""
for t in "$@"; do
  if [[ "$prev" == -R && "$t" == */*/* ]]; then gh_host="${t%%/*}"; fi
  if [[ "$prev" == --hostname ]]; then gh_host="$t"; fi
  prev="$t"
done
printf '%s\n' "$gh_host" >>"$R2P4F_STATE/ghhosts"
[[ "$gh_host" == github.com ]] || refuse gh "$@"
# Every modelled call names the repository: `-R github.com/jikig-ai/soleur`, or gh api with
# --hostname and the slug in the path. A call without it matches nothing below and is refused (S6).
R="-R github.com/jikig-ai/soleur"
rows_jq='.[]|"\(.databaseId) \(.headSha) \(.createdAt)"'
# A workflow's state, as gh's resolution sees it. copy starts from active (pre-disabled:<w> models a
# re-run after a partial disable); enable-staged starts from disabled_manually (pre-active:<w>).
wf_state() {
  local f="$R2P4F_STATE/wf-$1"
  if [[ -e "$f" ]]; then cat "$f"; return 0; fi
  case "$sub" in
    copy) if scn_has "pre-disabled:$1"; then echo disabled_manually; else echo active; fi ;;
    *) if scn_has "pre-active:$1"; then echo active; else echo disabled_manually; fi ;;
  esac
}
for w in "${GATE[@]}"; do
  if [[ "$sub" == copy && "$a" == "run list $R --workflow $w --limit 20 --json status --jq .[].status" ]]; then
    if scn_has "hang:$w"; then /usr/bin/sleep 20; fi
    if scn_has "inflight:$w"; then echo in_progress; fi
    if scn_has "inflight-after-disable:$w" && [[ -e "$R2P4F_STATE/disabled" ]]; then echo in_progress; fi
    echo completed; echo completed; exit 0
  fi
  if { [[ "$sub" == copy ]] && in_list "$w" "${CENSUS[@]}"; } || { [[ "$sub" == enable-staged ]] && in_list "$w" "${STAGED[@]}"; }; then
    if [[ "$a" == "api --hostname github.com repos/jikig-ai/soleur/actions/workflows/$w --jq .state" ]]; then
      wf_state "$w"; exit 0
    fi
  fi
  # gh's real resolution: disable looks only among active workflows, enable only among disabled ones;
  # a workflow already in the target state is "not found" and the call exits 1 (AN-4).
  if [[ "$sub" == copy && "$a" == "workflow disable $R $w" ]] && in_list "$w" "${CENSUS[@]}"; then
    [[ "$(wf_state "$w")" == active ]] || { echo "could not find any workflows named $w" >&2; exit 1; }
    echo disabled_manually >"$R2P4F_STATE/wf-$w"; : >"$R2P4F_STATE/disabled"; exit 0
  fi
  if [[ "$sub" == enable-staged && "$a" == "workflow enable $R $w" ]] && in_list "$w" "${STAGED[@]}"; then
    [[ "$(wf_state "$w")" != active ]] || { echo "could not find any workflows named $w" >&2; exit 1; }
    scn_has "notactive:$w" || echo active >"$R2P4F_STATE/wf-$w"
    exit 0
  fi
  if [[ "$sub" == redispatch ]] && in_list "$w" "${REDISP[@]}"; then
    if [[ "$a" == "workflow run $R $w --ref main -f reason=13199-p4-post-window-redispatch" ]]; then
      : >"$R2P4F_STATE/dispatched-$w"; exit 0
    fi
    if [[ "$a" == "run list $R --workflow $w --branch main --event workflow_dispatch --limit 5 --json databaseId,headSha,createdAt --jq $rows_jq" ]]; then
      # Run 100 predates the dispatch. Under noid its createdAt reads AFTER the local clock (a local
      # clock running behind), and no new run ever appears.
      old_ts="2026-12-14T06:00:00Z"; scn_has noid && old_ts="2026-12-14T07:00:01Z"
      if [[ ! -e "$R2P4F_STATE/dispatched-$w" ]] || scn_has noid; then printf '100 %s %s\n' "$R2P4F_HEAD" "$old_ts"; exit 0; fi
      if scn_has late && [[ ! -e "$R2P4F_STATE/runlist-$w" ]]; then
        : >"$R2P4F_STATE/runlist-$w"
        printf '100 %s %s\n' "$R2P4F_HEAD" "$old_ts"; exit 0
      fi
      sha="$R2P4F_HEAD"; if scn_has oldsha; then sha="$R2P4F_OLDHEAD"; fi
      # skew: GitHub stamps the new run BEFORE the local dispatch time (a local clock running ahead).
      ts="2026-12-14T07:00:05Z"; scn_has skew && ts="2026-12-14T06:59:58Z"
      printf '4242 %s %s\n100 %s %s\n' "$sha" "$ts" "$R2P4F_HEAD" "$old_ts"; exit 0
    fi
  fi
done
refuse gh "$@"
GH

  assert_fixture_dir "$d"  # re-asserted per write: a heredoc body above holds function heads
cat >"$d/bin/doppler" <<'DOPPLER'
#!/usr/bin/env bash
set -euo pipefail
. "$R2P4F_BIN/_common.sh"
a="$*"; sub="${R2P4F_SUB:-}"
P="soleur-infra-privileged"
BR="run --no-fallback -p $P -c prd_r2_move_13199 --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- $WRAP_S "
PR="run --no-fallback -p $P -c prd --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY -- $WRAP_S "
TI="run --no-fallback -p soleur -c prd_terraform --only-secrets AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY -- $WRAP_S "
if [[ "${1:-}" == run && "${2:-}" == --no-fallback ]]; then
  rec doppler "$@"
  cfg=""
  [[ "$a" == "$BR"* ]] && cfg=branch
  [[ "$a" == "$PR"* ]] && cfg=prd
  [[ "$a" == "$TI"* ]] && cfg=tia
  case "$sub:$cfg" in
    copy:branch | copy:prd | verify:branch | overwrite-prd:branch | probe-revoked:prd | probe-revoked:tia | probe-cross:prd | probe-cross:tia) ;;
    *) refuse doppler "$@" ;;
  esac
  IFS=, read -r -a names <<<"$8"
  for n in "${names[@]}"; do export "$n=FXSYN${R2P4F_NONCE}${n}"; done
  exec "${@:10}"
fi
case "$sub:$a" in
  "overwrite-prd:secrets get TF_STATE_AWS_ACCESS_KEY_ID --plain -p $P -c prd_r2_move_13199" | \
  "overwrite-prd:secrets get TF_STATE_AWS_SECRET_ACCESS_KEY --plain -p $P -c prd_r2_move_13199")
    rec doppler "$@"
    # Synthesized R2-shaped values (32 / 64 hex). get-fail: every get fails; get-fail-secret: only the
    # secret's; get-badshape: the id comes back one character long (33 hex).
    if scn_has get-fail; then exit 1; fi
    if [[ "$3" == TF_STATE_AWS_SECRET_ACCESS_KEY ]]; then
      if scn_has get-fail-secret; then exit 1; fi
      printf '%s\n' "$R2P4F_SECV"; exit 0
    fi
    if scn_has get-badshape; then printf '%s0\n' "$R2P4F_IDV"; exit 0; fi
    printf '%s\n' "$R2P4F_IDV"; exit 0 ;;
  "overwrite-prd:secrets set TF_STATE_AWS_ACCESS_KEY_ID -p $P -c prd --silent" | \
  "overwrite-prd:secrets set TF_STATE_AWS_SECRET_ACCESS_KEY -p $P -c prd --silent")
    # set-fail-id: the id's set fails without writing; set-hang-id: it commits, then hangs past the
    # step timeout (a kill that lands after Doppler committed).
    d="$(sha256sum)"
    if scn_has set-fail-id && [[ "$3" == TF_STATE_AWS_ACCESS_KEY_ID ]]; then rec doppler "$@"; exit 1; fi
    printf 'set %s %s\n' "$3" "${d%% *}" >>"$R2P4F_SETS"
    rec doppler "$@"
    if scn_has set-hang-id && [[ "$3" == TF_STATE_AWS_ACCESS_KEY_ID ]]; then /usr/bin/sleep 20; fi
    echo "set-output-discarded"; exit 0 ;;
  "overwrite-prd:activity --json")
    rec doppler "$@"
    # Workplace-wide feed, newest first. Before the writes: a0 (an earlier prd write of this project)
    # is the base. After both writes: a1, a2 (this project's two writes) on top, unless stale-activity
    # (nothing new), one-new (only a1) or other-project (the new entries name another project). The
    # newest entry, x9, is always another project's prd write: only a project-scoped read skips it.
    n_sets="$(grep -c '' "$R2P4F_SETS" || true)"
    printf '[{"id":"x9","text":"Modified secrets in prd","project":"other-proj","created_at":"2026-12-14T09:30:00.000Z"},'
    if [[ "$n_sets" == 2 ]] && ! scn_has stale-activity; then
      pj="$P"; scn_has other-project && pj="other-proj"
      printf '{"id":"a1","text":"Modified secrets in prd","project":"%s","created_at":"2026-12-14T09:00:01.123Z","user":{"email":"%s"}},' "$pj" "ops-${R2P4F_NONCE}@example.invalid"
      scn_has one-new || printf '{"id":"a2","text":"Modified secrets in prd","project":"%s","created_at":"2026-12-14T09:00:00.456Z","user":{"email":"%s"}},' "$pj" "ops-${R2P4F_NONCE}@example.invalid"
    fi
    printf '{"id":"a3","text":"Modified secrets in prd_r2_move_13199","project":"%s","created_at":"2026-12-14T08:00:00.000Z"},' "$P"
    printf '{"id":"a0","text":"Modified secrets in prd","project":"%s","created_at":"2026-12-13T08:00:00.000Z"}]\n' "$P"
    exit 0 ;;
  "teardown-config:configs tokens -p $P -c prd_r2_move_13199 --json")
    rec doppler "$@"
    if scn_has tokens1; then printf '[{"slug":"st_branch","key":"dp.st.%s"}]\n' "$R2P4F_NONCE"; else echo '[]'; fi
    exit 0 ;;
  "teardown-config:configs tokens -p $P -c prd --json")
    rec doppler "$@"; printf '[{"name":"ci-prd","slug":"st_ci_prd","key":"dp.st.%s"}]\n' "$R2P4F_NONCE"; exit 0 ;;
  "teardown-config:configs delete prd_r2_move_13199 -p $P --yes")
    rec doppler "$@"; echo "NAME  ENVIRONMENT  prd"; exit 0 ;;
  "teardown-config:configs -p $P --json")
    rec doppler "$@"
    if scn_has configs-left; then echo '[{"name":"prd"},{"name":"prd_r2_move_13199"}]'; else echo '[{"name":"prd"}]'; fi
    exit 0 ;;
  "teardown-config:run clean --dry-run --all")
    rec doppler "$@"; printf '/fake/home/.doppler/fallback/.run-%s.json\n' a1 b2 c3; exit 0 ;;
  "teardown-config:run clean --all")
    rec doppler "$@"; echo "removed fallback files"; exit 0 ;;
esac
rec doppler "$@"
refuse doppler "$@"
DOPPLER

  assert_fixture_dir "$d"  # re-asserted per write: a heredoc body above holds function heads
cat >"$d/bin/git" <<'GIT'
#!/usr/bin/env bash
set -euo pipefail
. "$R2P4F_BIN/_common.sh"
rec git "$@"
if [[ "${R2P4F_SUB:-}" == redispatch && "$*" == "ls-remote origin refs/heads/main" ]]; then
  printf '%s\trefs/heads/main\n' "$R2P4F_HEAD"; exit 0
fi
refuse git "$@"
GIT

  assert_fixture_dir "$d"  # re-asserted per write: a heredoc body above holds function heads
cat >"$d/bin/date" <<'DATE'
#!/usr/bin/env bash
set -euo pipefail
. "$R2P4F_BIN/_common.sh"
rec date "$@"
[[ "$*" == "-u +%Y-%m-%dT%H:%M:%SZ" ]] || refuse date "$@"
echo "2026-12-14T07:00:00Z"
DATE

  assert_fixture_dir "$d"  # re-asserted per write: a heredoc body above holds function heads
cat >"$d/bin/sleep" <<'SLEEP'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$R2P4F_SLEEPS"
SLEEP

# The fake wrapper: records its argv and shell flags, prints say-shaped lines per mode and scenario.
  assert_fixture_dir "$d"  # re-asserted per write: a heredoc body above holds function heads
cat >"$d/r2-state-move.sh" <<'WRAPPER'
#!/usr/bin/env bash
set -euo pipefail
. "$R2P4F_BIN/_common.sh"
printf '%s\t%s\n' "$-" "$(render "$@")" >>"$R2P4F_WLOG"
mode="${1:-}"; shift || true
group="" expect="" pfx="" pair="" object=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --group) group="$2"; shift 2 ;;
    --expect) expect="$2"; shift 2 ;;
    --expect-key-prefix) pfx="$2"; shift 2 ;;
    --pair) pair="$2"; shift 2 ;;
    --object) object="$2"; shift 2 ;;
    *) shift ;;
  esac
done
[[ "$group" == shared ]] || refuse wrapper "$mode"
# Each say body is also appended to the suite-wide say log, tagged with its mode; the TD2 parity row
# matches every body against the say/die formats the real scripts/r2-state-move.sh reaches in that mode.
say() { printf '%s\t%s\n' "$mode" "$*" >>"$R2P4F_SAYLOG"; printf '%s %s\n' "$TS" "$*"; }
sha() { printf '%064d' "$1"; }
lin="5f0c3a1e-7b2d-4c8e-9a6f-0d1e2f3a4b5c"
case "$mode" in
  key-prefixes)
    if scn_has kp-same; then say "new_key_prefix=$R2P4F_OLD_TFS legacy_read_prefix=$R2P4F_LRP"
    else say "new_key_prefix=$R2P4F_NEW_TFS legacy_read_prefix=$R2P4F_LRP"; fi
    if scn_has canary; then echo "$R2P4F_CANARY raw line"; fi ;;
  probe-legacy)
    if [[ "$expect" == open ]]; then say "loaded key_prefix=$R2P4F_OLD_TFS group=shared"; say "open"; exit 0; fi
    say "loaded key_prefix=$pfx group=shared"
    if scn_has still-open && [[ -z "$pair" && "$pfx" == "$R2P4F_OLD_TFS" ]]; then say "STILL-OPEN"; exit 1; fi
    if scn_has clock && [[ -z "$pair" && "$pfx" == "$R2P4F_OLD_TFS" ]]; then say "error code=403 reason=clock"; exit 2; fi
    say "refused" ;;
  probe-scope)
    say "loaded key_prefix=$pfx group=shared"
    if scn_has scope-open; then say "UNEXPECTED-OPEN"; exit 1; fi
    say "refused" ;;
  copy-and-prove)
    # The real wrapper's order: the legacy listing re-read, the soleur listing, then the receipts.
    say "loaded key_prefix=$R2P4F_NEW_TFS group=shared"; say "listing ok side=legacy count=10"
    if scn_has copy-refused; then say "refused reason=destination-not-empty"; exit 2; fi
    say "listing empty side=soleur"
    for i in 1 2 3 4 5 6 7 8 9; do
      say "validated index=$i bytes=1024 sha256=$(sha "$i") serial=$i lineage=$lin"
      say "put index=$i code=200"
      if scn_has copy-differ && [[ "$i" == 2 ]]; then say "sha256 differ index=2"; exit 1; fi
      say "sha256 equal index=$i"; say "lineage equal index=$i"; say "serial equal index=$i"
    done
    say "listing unchanged side=legacy"; say "listing equal side=soleur"
    for i in 1 2 3 4 5 6 7 8 9; do
      say "copied index=$i sha256=$(sha "$i") serial=$i lineage=$lin etag=$(printf '%032d' "$i") instances=3"
    done
    if ! scn_has copy-missing-final; then say "copied count=9 manifest=$R2P4F_HEX"; fi ;;
  verify)
    say "loaded key_prefix=$R2P4F_NEW_TFS group=shared"
    if scn_has verify-differ; then say "sha256 differ index=1"; exit 1; fi
    for i in 1 2 3 4 5 6 7 8 9; do say "sha256 equal index=$i"; done
    say "manifest equal"; say "listing unchanged side=legacy"; say "listing unchanged side=soleur"
    if ! scn_has verify-no-final; then say "verified count=9 manifest=$R2P4F_HEX"; fi ;;
  state-meta)
    say "loaded key_prefix=$pfx group=shared"
    if scn_has after-boundary-2 && [[ "$object" == 2 ]]; then say "after-boundary index=2 serial=7"; exit 1; fi
    if scn_has wrong-index && [[ "$object" == 3 ]]; then say "before-boundary index=4 etag=$(printf '%032d' 4)"; exit 0; fi
    if scn_has no-index && [[ "$object" == 1 ]]; then say "before-boundary etag=$(printf '%032d' 1)"; exit 0; fi
    say "before-boundary index=$object etag=$(printf '%032d' "$object")" ;;
  *) refuse wrapper "$mode" ;;
esac
WRAPPER
  chmod +x "$d/bin/gh" "$d/bin/doppler" "$d/bin/git" "$d/bin/date" "$d/bin/sleep" "$d/r2-state-move.sh"
}
write_fakes "$FAKES"

# --- runner --------------------------------------------------------------------------------------
# fence_run <script> <fake-sub> <scenario> [env:NAME=VAL | flag:<bash flag>]... -- <fence args...>
# Sets RUN, RC, OUT, ERR. Each run gets its own sandbox: the script copy, the fake wrapper, the logs.
RUN_N=0
fence_run() {
  local script="$1" fsub="$2" scn="$3"
  shift 3
  local -a xenv=() flags=()
  while [[ $# -gt 0 && "$1" != -- ]]; do
    case "$1" in
      env:*) xenv+=("${1#env:}") ;;
      flag:*) flags+=("${1#flag:}") ;;
    esac
    shift
  done
  [[ $# -gt 0 ]] && shift
  RUN_N=$((RUN_N + 1))
  RUN="$SUITE_ROOT/runs/$RUN_N"
  assert_fixture_dir "$RUN"
  mkdir -p "$RUN/scripts" "$RUN/home"
  if [[ -f "$script" ]]; then cp "$script" "$RUN/scripts/r2-p4-fence.sh"; fi
  cp "$FAKES/r2-state-move.sh" "$RUN/scripts/r2-state-move.sh"
  : >"$RUN/log"; : >"$RUN/refusals"; : >"$RUN/wlog"; : >"$RUN/sets"; : >"$RUN/sleeps"; : >"$RUN/ghhosts"
  RC=0
  /usr/bin/env -i PATH="$FAKES/bin:/usr/bin:/bin" HOME="$RUN/home" LC_ALL=C TMPDIR="$RUN" \
    R2P4F_BIN="$FAKES/bin" R2P4F_LOG="$RUN/log" R2P4F_REFUSALS="$RUN/refusals" R2P4F_WLOG="$RUN/wlog" \
    R2P4F_SETS="$RUN/sets" R2P4F_SLEEPS="$RUN/sleeps" R2P4F_STATE="$RUN" R2P4F_SUB="$fsub" \
    R2P4F_SCN="$scn" R2P4F_NONCE="$NONCE" R2P4F_CANARY="$CANARY" R2P4F_HEX="$HEX" \
    R2P4F_OLD_TFS="$OLD_TFS" R2P4F_NEW_TFS="$NEW_TFS" R2P4F_LRP="$LRP" \
    R2P4F_HEAD="$HEAD_SHA" R2P4F_OLDHEAD="$OLD_HEAD" R2P4F_IDV="$IDV" R2P4F_SECV="$SECV" \
    R2P4F_SAYLOG="$SAYLOG" "${xenv[@]}" /usr/bin/bash "${flags[@]}" "$RUN/scripts/r2-p4-fence.sh" "$@" >"$RUN/out" 2>"$RUN/err" || RC=$?
  OUT="$(cat "$RUN/out")"
  ERR="$(cat "$RUN/err")"
}

# listing_cmds <print-output-file>: the fake-visible commands of a --print listing, one per line. A
# pipeline splits on " | " (and on the gated " |?id " / " |?secret "; a trailing gate is cut); segments
# run by real tools (jq, awk) are dropped; ">/dev/null" is cut.
listing_cmds() {
  local line cmd rest seg
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ ! "$line" =~ ^step=[0-9]+\ (.+)$ ]]; then printf 'NOT-A-LISTING-LINE\n'; continue; fi
    cmd="${BASH_REMATCH[1]}"
    cmd="${cmd//" |?id "/" | "}"; cmd="${cmd//" |?secret "/" | "}"
    cmd="${cmd%" |?id"}"; cmd="${cmd%" |?secret"}"
    rest="$cmd"
    while :; do
      seg="${rest%% | *}"; seg="${seg% >/dev/null}"
      case "${seg%% *}" in gh|doppler|date|git) printf '%s\n' "$seg" ;; esac
      [[ "$rest" == *" | "* ]] || break
      rest="${rest#* | }"
    done
  done <"$1"
}

# same_lines <a> <b>: 0 when the two strings are identical line for line; prints the first mismatch.
same_lines() {
  [[ "$1" == "$2" ]] && return 0
  local -a x y; local i
  mapfile -t x <<<"$1"; mapfile -t y <<<"$2"
  for ((i = 0; i < ${#x[@]} || i < ${#y[@]}; i++)); do
    if [[ "${x[i]:-<none>}" != "${y[i]:-<none>}" ]]; then
      printf '    first mismatch at %d:\n      want: %s\n      got:  %s\n' "$((i + 1))" "${x[i]:-<none>}" "${y[i]:-<none>}" >&2
      return 1
    fi
  done
  return 1
}

ok() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
ko() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
check() { if [[ "$1" == 0 ]]; then ok "$2"; else ko "$2"; fi; }
tv() { if "$@"; then echo 0; else echo 1; fi; }
# expect_ok <msg> <fn> [args...] / expect_fail: run the check in THIS shell (not a command
# substitution), so the RUN it leaves behind is the one the next assertion reads.
expect_ok() { local msg="$1"; shift; if "$@"; then ok "$msg"; else ko "$msg"; fi; }
expect_fail() { local msg="$1"; shift; if "$@" 2>/dev/null; then ko "$msg"; else ok "$msg"; fi; }
log_lines() { grep -c '' "$RUN/log" || true; }
no_needles() {
  local f n
  for f in "$RUN/out" "$RUN/err" "$RUN/log" "$RUN/wlog"; do
    for n in "${NEEDLES[@]}"; do grep -qF -- "$n" "$f" && return 1; done
  done
  return 0
}

# --- expected sequences (built from the plan's strings, not from the script) ----------------------
args_for() {
  case "$1" in
    copy) printf '%s\n' "$OLD_TFS" "$NEW_TFS" ;;
    probe-revoked) printf '%s\n' "$OLD_TFS" "$OLD_TIA" ;;
    verify | overwrite-prd) printf '%s\n' "$OLD_TFS" "$NEW_TFS" "$HEX" ;;
    probe-cross) printf '%s\n' "$NEW_TFS" "$NEW_TIA" "${RECEIPTS[@]}" ;;
    enable-staged) printf '%s\n' "$HEX" ;;
    redispatch) printf '%s\n' apply-github-infra.yml apply-sentry-infra.yml apply-github-infra.yml ;;
    *) : ;;
  esac
}
expected_seq() {
  local w r n s l
  case "$1" in
    copy)
      for w in "${GATE[@]}"; do render gh run list -R github.com/jikig-ai/soleur --workflow "$w" --limit 20 --json status --jq '.[].status'; echo; done
      render "${UTC[@]}"; echo
      for w in "${CENSUS[@]}"; do
        render gh api --hostname github.com "repos/jikig-ai/soleur/actions/workflows/$w" --jq .state; echo
        render gh workflow disable -R github.com/jikig-ai/soleur "$w"; echo
      done
      for w in "${GATE[@]}"; do render gh run list -R github.com/jikig-ai/soleur --workflow "$w" --limit 20 --json status --jq '.[].status'; echo; done
      render "${UTC[@]}"; echo
      render "${BRANCH_RUN[@]}" "${WRAP[@]}" key-prefixes --group shared --reject-key-prefix "$OLD_TFS"; echo
      render "${PRD_RUN[@]}" "${WRAP[@]}" probe-legacy --group shared --expect open --reject-key-prefix "$NEW_TFS"; echo
      render "${BRANCH_RUN[@]}" "${WRAP[@]}" copy-and-prove --group shared --reject-key-prefix "$OLD_TFS" --expect-key-prefix "$NEW_TFS"; echo ;;
    probe-revoked)
      render "${PRD_RUN[@]}" "${WRAP[@]}" probe-legacy --group shared --expect refused --expect-key-prefix "$OLD_TFS" --poll 300; echo
      render "${TIA_RUN[@]}" "${WRAP[@]}" probe-legacy --group shared --pair tier-a --expect refused --expect-key-prefix "$OLD_TIA" --poll 300; echo ;;
    verify)
      render "${BRANCH_RUN[@]}" "${WRAP[@]}" verify --group shared --reject-key-prefix "$OLD_TFS" --expect-key-prefix "$NEW_TFS" --receipt-manifest "$HEX"; echo ;;
    overwrite-prd)
      render "${BRANCH_RUN[@]}" "${WRAP[@]}" verify --group shared --reject-key-prefix "$OLD_TFS" --expect-key-prefix "$NEW_TFS" --receipt-manifest "$HEX"; echo
      render doppler activity --json; echo
      # Secret first, then id, as scripts/r2-mint-receive.py writes them.
      for n in TF_STATE_AWS_SECRET_ACCESS_KEY TF_STATE_AWS_ACCESS_KEY_ID; do
        render doppler secrets get "$n" --plain -p soleur-infra-privileged -c prd_r2_move_13199; echo
      done
      for n in TF_STATE_AWS_SECRET_ACCESS_KEY TF_STATE_AWS_ACCESS_KEY_ID; do
        render doppler secrets get "$n" --plain -p soleur-infra-privileged -c prd_r2_move_13199; echo
        render doppler secrets set "$n" -p soleur-infra-privileged -c prd --silent; echo
      done
      render doppler activity --json; echo ;;
    probe-cross)
      render "${PRD_RUN[@]}" "${WRAP[@]}" probe-legacy --group shared --expect refused --expect-key-prefix "$NEW_TFS" --positive-control soleur; echo
      render "${TIA_RUN[@]}" "${WRAP[@]}" probe-legacy --group shared --pair tier-a --expect refused --expect-key-prefix "$NEW_TIA" --positive-control soleur; echo
      for r in "${RECEIPTS[@]}"; do
        IFS=: read -r n s w l <<<"$r"
        render "${PRD_RUN[@]}" "${WRAP[@]}" state-meta --group shared --side soleur --object "$n" --expect-key-prefix "$NEW_TFS" --receipt-sha256 "$s" --receipt-serial "$w" --receipt-lineage "$l"; echo
      done
      render "${PRD_RUN[@]}" "${WRAP[@]}" probe-scope --group shared --expect-key-prefix "$NEW_TFS"; echo
      render "${TIA_RUN[@]}" "${WRAP[@]}" probe-scope --group shared --pair tier-a --expect-key-prefix "$NEW_TIA"; echo ;;
    teardown-config)
      render doppler configs tokens -p soleur-infra-privileged -c prd_r2_move_13199 --json; echo
      render doppler configs tokens -p soleur-infra-privileged -c prd --json; echo
      render doppler configs delete prd_r2_move_13199 -p soleur-infra-privileged --yes; echo
      render doppler configs -p soleur-infra-privileged --json; echo
      render doppler run clean --dry-run --all; echo
      render doppler run clean --all; echo ;;
    enable-staged)
      for w in "${STAGED[@]}"; do
        render gh api --hostname github.com "repos/jikig-ai/soleur/actions/workflows/$w" --jq .state; echo
        render gh workflow enable -R github.com/jikig-ai/soleur "$w"; echo
      done
      for w in "${STAGED[@]}"; do render gh api --hostname github.com "repos/jikig-ai/soleur/actions/workflows/$w" --jq .state; echo; done
      render "${UTC[@]}"; echo ;;
    redispatch)
      for w in apply-github-infra.yml apply-sentry-infra.yml; do
        render git ls-remote origin refs/heads/main; echo
        render "${UTC[@]}"; echo
        render gh run list -R github.com/jikig-ai/soleur --workflow "$w" --branch main --event workflow_dispatch --limit 5 --json databaseId,headSha,createdAt --jq "$RUNROWS_JQ"; echo
        render gh workflow run -R github.com/jikig-ai/soleur "$w" --ref main -f "$REASON"; echo
        render gh run list -R github.com/jikig-ai/soleur --workflow "$w" --branch main --event workflow_dispatch --limit 5 --json databaseId,headSha,createdAt --jq "$RUNROWS_JQ"; echo
      done ;;
  esac
}

# chk_happy <script> <sub>: the happy run exits 0, records exactly the expected sequence, trips no
# fake refusal and ends with `done sub=<sub>`.
chk_happy() {
  local script="$1" sub="$2" scn="${3:-}"
  local -a a=()
  mapfile -t a < <(args_for "$sub")
  fence_run "$script" "$sub" "$scn" -- "$sub" "${a[@]}"
  local want got
  want="$(expected_seq "$sub")"; got="$(cat "$RUN/log")"
  [[ "$RC" == 0 ]] || { echo "    rc=$RC"; return 1; }
  same_lines "$want" "$got" || return 1
  [[ ! -s "$RUN/refusals" ]] || { echo "    refusals: $(head -c 300 "$RUN/refusals")"; return 1; }
  [[ "$OUT" =~ (^|$'\n')done\ sub=$sub\ steps=[0-9]+$ ]] || { echo "    no done line"; return 1; }
  return 0
}

# chk_print_none <script> <sub>: --print exits 0, lists only step= lines, and runs nothing.
chk_print_none() {
  local script="$1" sub="$2"
  local -a a=()
  mapfile -t a < <(args_for "$sub")
  fence_run "$script" "$sub" "" -- "$sub" "${a[@]}" --print
  [[ "$RC" == 0 && -n "$OUT" && ! -s "$RUN/log" && ! -s "$RUN/wlog" && ! -s "$RUN/sleeps" ]] || return 1
  ! grep -qvE '^step=[0-9]+ ' "$RUN/out"
}

# chk_listing <script> <sub>: the --print listing names exactly the commands the happy run records.
chk_listing() {
  local script="$1" sub="$2"
  local -a a=()
  mapfile -t a < <(args_for "$sub")
  fence_run "$script" "$sub" "" -- "$sub" "${a[@]}" --print
  [[ "$RC" == 0 && -s "$RUN/out" ]] || return 1
  local listing; listing="$(listing_cmds "$RUN/out")"
  fence_run "$script" "$sub" "" -- "$sub" "${a[@]}"
  [[ "$RC" == 0 ]] || return 1
  same_lines "$listing" "$(cat "$RUN/log")"
}

# chk_stop <script> <sub> <scenario> <step> <reason> <max-log-lines> [fence args...]: the run exits 1,
# prints `stopped sub=<sub> step=<k> reason=<r>`, made no call after step k, and leaked no needle.
chk_stop() {
  local script="$1" sub="$2" scn="$3" k="$4" reason="$5" maxlog="$6"
  shift 6
  local -a a=()
  if [[ $# -gt 0 ]]; then a=("$@"); else mapfile -t a < <(args_for "$sub"); fi
  fence_run "$script" "$sub" "$scn" -- "$sub" "${a[@]}"
  [[ "$RC" == 1 ]] || { echo "    rc=$RC"; return 1; }
  [[ "$OUT" =~ (^|$'\n')stopped\ sub=$sub\ step=$k\ reason=$reason$ ]] || { echo "    out tail: $(tail -1 "$RUN/out")"; return 1; }
  (($(log_lines) <= maxlog)) || { echo "    $(log_lines) calls recorded, want <= $maxlog"; return 1; }
  [[ ! "$OUT" =~ (^|$'\n')done\  ]] || return 1
  no_needles
}

# chk_xtrace <script> <how>: the script refuses before any call.
chk_xtrace() {
  local script="$1" how="$2"
  case "$how" in
    x) fence_run "$script" copy "" flag:-x -- copy "$OLD_TFS" "$NEW_TFS" ;;
    oxtrace) fence_run "$script" copy "" flag:-o flag:xtrace -- copy "$OLD_TFS" "$NEW_TFS" ;;
    shellopts) fence_run "$script" copy "" env:SHELLOPTS=xtrace -- copy "$OLD_TFS" "$NEW_TFS" ;;
    xtracefd) fence_run "$script" copy "" env:BASH_XTRACEFD=2 -- copy "$OLD_TFS" "$NEW_TFS" ;;
  esac
  [[ "$RC" == 78 && ! -s "$RUN/log" && ! -s "$RUN/wlog" ]]
}

# chk_usage <script> <args...>: usage refusal, exit 64, zero calls.
chk_usage() {
  local script="$1"; shift
  fence_run "$script" none "" -- "$@"
  [[ "$RC" == 64 && ! -s "$RUN/log" && ! -s "$RUN/wlog" && "$ERR" == *usage* ]]
}

# chk_env_prefix <script>: every wrapper launch carries the exact env -u prefix and runs under -p.
chk_env_prefix() {
  local script="$1" wraps line flags n=0
  chk_happy "$script" copy >/dev/null || return 1
  wraps="$(render "${WRAP[@]}")"
  while IFS= read -r line; do
    [[ "$line" == "doppler run "* ]] || continue
    n=$((n + 1))
    [[ "$line" == *" -- $wraps "* ]] || return 1
  done <"$RUN/log"
  [[ "$n" == 3 ]] || return 1
  while IFS=$'\t' read -r flags line; do
    [[ "$flags" == *p* ]] || return 1
  done <"$RUN/wlog"
  [[ "$(grep -c '' "$RUN/wlog")" == 3 ]]
}

# chk_redispatch_oldsha <script>: a run whose headSha is not the captured main HEAD stops the chain.
chk_redispatch_oldsha() {
  chk_stop "$1" redispatch oldsha 5 head-sha 5 apply-github-infra.yml apply-sentry-infra.yml || return 1
  ! grep -qF 'workflow run apply-sentry-infra.yml' "$RUN/log"
}

# make_mutant <name> <from> <to> [<from> <to>]...: a copy of the script with each literal replaced
# once. Fails (anchor missing) when a <from> is not in the script.
make_mutant() {
  local name="$1" body from to
  shift
  MUT="$SUITE_ROOT/mut/$name.sh"
  assert_fixture_dir "$MUT"
  [[ -f "$FENCE" ]] || return 1
  body="$(cat "$FENCE")"
  while [[ $# -ge 2 ]]; do
    from="$1"; to="$2"; shift 2
    [[ "$body" == *"$from"* ]] || return 1
    body="${body/"$from"/"$to"}"
  done
  printf '%s\n' "$body" >"$MUT"
}

# ==================================================================================================
echo "--- instrument self-test ---"
got="$( (PASS=0; FAIL=0; assert_eq a b "x" >/dev/null; echo "$PASS/$FAIL") )"
assert_eq "0/1" "$got" "I.1: assert_eq counts a mismatch as a failure"
got="$( (PASS=0; FAIL=0; check 1 "x" >/dev/null; check 0 "y" >/dev/null; echo "$PASS/$FAIL") )"
assert_eq "1/1" "$got" "I.2: check counts 0 as a pass and non-zero as a failure"
assert_eq "0 1" "$(tv true) $(tv false)" "I.3: tv prints 0 for a true test and 1 for a false one"
_ifix="$SUITE_ROOT/instrument.txt"
assert_fixture_dir "$_ifix"
printf '%s\n' 'step=1 gh workflow disable a.yml' \
  "step=2 doppler secrets get X --plain | doppler secrets set X --silent >/dev/null" \
  "step=3 doppler activity --json | jq -r '.[]|.x'" \
  "step=4 doppler secrets get Y --plain |?id" \
  "step=5 doppler secrets get Z --plain |?secret doppler secrets set Z --silent >/dev/null" >"$_ifix"
assert_eq "$(printf '%s\n' 'gh workflow disable a.yml' 'doppler secrets get X --plain' 'doppler secrets set X --silent' 'doppler activity --json' \
  'doppler secrets get Y --plain' 'doppler secrets get Z --plain' 'doppler secrets set Z --silent')" \
  "$(listing_cmds "$_ifix")" "I.4: listing_cmds splits pipelines and gated pipes, drops jq, cuts a trailing gate and >/dev/null"
# I.F3: the F3 comparison catches a listing whose second command differs by one argument.
_l="$(printf '%s\n' 'gh workflow disable a.yml' 'gh workflow disable b.yml')"
_r="$(printf '%s\n' 'gh workflow disable a.yml' 'gh workflow disable c.yml')"
assert_eq "1 0" "$(tv same_lines "$_l" "$_r" 2>/dev/null) $(tv same_lines "$_l" "$_l")" \
  "I.F3: same_lines fails a one-argument difference at the second command and passes an identical pair"
assert_eq "'.[].status' a.yml 'it'\\''s'" "$(q '.[].status') $(q a.yml) $(q "it's")" \
  "I.5: q quotes a word with unsafe characters and leaves a safe word bare"
_rc=0
# shellcheck disable=SC2030,SC2034  # a subshell on purpose: the probe must not touch the real counters
(PASS=0; FAIL=0; SKIPPED=0; print_results 5) >/dev/null 2>&1 || _rc=$?
assert_eq 1 "$_rc" "I.6: print_results <N> fails a run with fewer assertions than N"

# ==================================================================================================
echo "--- F1: --print runs nothing ---"
for sub in "${SUBS[@]}"; do
  expect_ok "F1.$sub: --print exits 0, lists only step= lines, records zero calls" chk_print_none "$FENCE" "$sub"
done

echo "--- FH1: happy path per subcommand, exact call sequence ---"
for sub in "${SUBS[@]}"; do
  expect_ok "FH1.$sub: exit 0, exact recorded sequence, no fake refusal, done line" chk_happy "$FENCE" "$sub"
  expect_ok "FH1.$sub.values: no secret value, canary, email or token key in stdout, stderr or any argv" no_needles
  if grep -q 'unbound variable' "$RUN/err"; then ko "FH1.$sub.nounset: no unbound-variable error"; else ok "FH1.$sub.nounset: no unbound-variable error"; fi
done

echo "--- F3: --print listing equals the recorded calls ---"
for sub in "${SUBS[@]}"; do
  expect_ok "F3.$sub: the listing's commands equal the recorded argv, in order" chk_listing "$FENCE" "$sub"
done

echo "--- value-free stdout ---"
_vf_re='^(step=[0-9]+ [a-z0-9_-]+|done sub=[a-z-]+ steps=[0-9]+|stopped sub=[a-z-]+ step=[0-9]+ reason=[a-z-]+( wrapper_rc=[0-9]+| rc=[0-9]+| cause=[a-z-]+)?|toggle workflow=[a-z0-9.-]+ already=[a-z_]+|[ax][0-9]|[ax][0-9] [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}\.[0-9]{1,9}Z|[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?Z( [A-Za-z][A-Za-z0-9-]*| [a-z][a-z0-9_]*=[A-Za-z0-9._:+/=-]+)*|completed|active|disabled_manually|0|prd|st_[a-z_]+|dry_run_files=[0-9]+ named=[0-9]+|clean_lines=[0-9]+|[0-9a-f]{40}'$'\t''refs/heads/main|[0-9]+ [0-9a-f]{40} [0-9TZ:-]+|redispatched workflow=[a-z.-]+ run_id=[0-9]+ head_sha=[0-9a-f]{40})$'
for sub in "${SUBS[@]}"; do
  mapfile -t _a < <(args_for "$sub")
  fence_run "$FENCE" "$sub" "" -- "$sub" "${_a[@]}"
  _bad="$(grep -cvE "$_vf_re" "$RUN/out" || true)"
  [[ -s "$RUN/out" ]] || _bad="empty stdout"
  assert_eq 0 "$_bad" "V.$sub: every stdout line is in the value-free grammar"
done
fence_run "$FENCE" overwrite-prd "" -- overwrite-prd "$OLD_TFS" "$NEW_TFS" "$HEX"
_want_sets="$(d1="$(printf '%s' "$IDV" | sha256sum)"; d2="$(printf '%s' "$SECV" | sha256sum)"
  printf 'set TF_STATE_AWS_SECRET_ACCESS_KEY %s\nset TF_STATE_AWS_ACCESS_KEY_ID %s\n' "${d2%% *}" "${d1%% *}")"
assert_eq "$_want_sets" "$(cat "$RUN/sets")" "V.pipe: each prd value reaches doppler secrets set on stdin, exactly (no trailing newline), never argv"
assert_eq 0 "$(grep -c "set-output-discarded" "$RUN/out" || true)" "V.pipe.silent: doppler secrets set output is discarded"
assert_eq "$(printf '%s\n' 'a1 2026-12-14T09:00:01.123Z' 'a2 2026-12-14T09:00:00.456Z')" \
  "$(grep -E '\.[0-9]+Z$' "$RUN/out" || true)" \
  "V.activity: this project's two new prd writes are printed (another project's newer write is skipped), nothing else from the log"
assert_eq "a0" "$(grep -xE 'a[0-9]|x[0-9]' "$RUN/out" || true)" "V.activity.base: the base is this project's newest prd write before the writes"
fence_run "$FENCE" teardown-config "" -- teardown-config
assert_eq "st_ci_prd" "$(grep -E '^st_' "$RUN/out" || true)" "V.slugs: the prd token read prints slugs only, never a token value"

echo "--- F2: stop at the first unexpected line ---"
expect_ok "F2.copy.gate: an in-flight run at gate step 3 stops before any disable" chk_stop "$FENCE" copy "inflight:apply-github-infra.yml" 3 unexpected-line 3
assert_eq 0 "$(grep -c 'workflow disable' "$RUN/log" || true)" "F2.copy.gate.nodisable: nothing was disabled"
expect_ok "F2.copy.regate: an in-flight run seen after the disable stops at step 40" chk_stop "$FENCE" copy "inflight-after-disable:apply-sentry-infra.yml" 40 unexpected-line 40
assert_eq 0 "$(grep -c '^doppler' "$RUN/log" || true)" "F2.copy.regate.nocopy: no wrapper launch after the re-gate stop"
expect_ok "F2.copy.canary: an out-of-grammar wrapper line stops at step 43 as unexpected-line, its content never printed" chk_stop "$FENCE" copy canary 43 unexpected-line 43
assert_eq 0 "$(grep -c 'copy-and-prove\|probe-legacy' "$RUN/log" || true)" "F2.copy.canary.nolater: no control probe or copy after the stop"
# AN-3: a say-grammar wrapper line names its verdict and the wrapper's own exit code.
expect_ok "F2.copy.d5: key-prefixes printing the old prefix as new stops at step 43 as wrapper-mismatch, rc 0" chk_stop "$FENCE" copy kp-same 43 "wrapper-mismatch wrapper_rc=0" 43
expect_ok "F2.copy.differ: a differ line stops at step 45 as wrapper-differ, rc 1" chk_stop "$FENCE" copy copy-differ 45 "wrapper-differ wrapper_rc=1" 45
expect_ok "F2.copy.refused: a refusal stops at step 45 naming the wrapper's reason and rc 2" chk_stop "$FENCE" copy copy-refused 45 "wrapper-refused-destination-not-empty wrapper_rc=2" 45
assert_eq 0 "$(grep -c 'refused reason=' "$RUN/out" || true)" "F2.copy.refused.unprinted: the rejected wrapper line itself is not printed"
expect_ok "F2.copy.final: no copied count=9 manifest line stops at step 45" chk_stop "$FENCE" copy copy-missing-final 45 missing-line 45
expect_ok "F2.probe-revoked: STILL-OPEN stops at step 1 as wrapper-still-open, rc 1; Tier-A probe not run" chk_stop "$FENCE" probe-revoked still-open 1 "wrapper-still-open wrapper_rc=1" 1
expect_ok "F2.probe-revoked.clock: a clock error stops at step 1 as wrapper-error-clock, rc 2" chk_stop "$FENCE" probe-revoked clock 1 "wrapper-error-clock wrapper_rc=2" 1
expect_ok "F2.verify: a differ limb stops at step 1 as wrapper-differ, rc 1" chk_stop "$FENCE" verify verify-differ 1 "wrapper-differ wrapper_rc=1" 1
expect_ok "F2.verify.final: no verified count=9 manifest=<hex> line stops at step 1" chk_stop "$FENCE" verify verify-no-final 1 missing-line 1
expect_ok "F2.probe-cross.boundary: after-boundary at object 2 stops at step 4 as wrapper-after-boundary, rc 1" chk_stop "$FENCE" probe-cross after-boundary-2 4 "wrapper-after-boundary wrapper_rc=1" 4
assert_eq 0 "$(grep -c -- '--object 3' "$RUN/log" || true)" "F2.probe-cross.nolater: object 3 never read"
expect_ok "F2.probe-cross.scope: UNEXPECTED-OPEN stops at step 12 as wrapper-unexpected-open, rc 1" chk_stop "$FENCE" probe-cross scope-open 12 "wrapper-unexpected-open wrapper_rc=1" 12
expect_ok "F2.probe-cross.index: a before-boundary line for another index stops at step 5" chk_stop "$FENCE" probe-cross wrong-index 5 "wrapper-mismatch wrapper_rc=0" 5
expect_ok "F2.probe-cross.noindex: a before-boundary line without index= stops at step 3 (Q4)" chk_stop "$FENCE" probe-cross no-index 3 "wrapper-mismatch wrapper_rc=0" 3
expect_ok "F2.teardown.tokens: a branch-config token stops before the delete" chk_stop "$FENCE" teardown-config tokens1 1 unexpected-line 1
assert_eq 0 "$(grep -c 'configs delete' "$RUN/log" || true)" "F2.teardown.nodelete: the branch config was not deleted"
expect_ok "F2.teardown.listing: a config other than prd stops at step 4" chk_stop "$FENCE" teardown-config configs-left 4 unexpected-line 4
expect_ok "F2.enable-staged: a workflow not reading active stops before enable_utc" chk_stop "$FENCE" enable-staged "notactive:apply-github-infra.yml" 19 unexpected-line 19
assert_eq 0 "$(grep -c '^date' "$RUN/log" || true)" "F2.enable-staged.nodate: enable_utc not recorded"

echo "--- overwrite-prd: the verify gate, the gated pipe, the write-time read (UI-2, S5, Q3, AN-6) ---"
_ow=("$OLD_TFS" "$NEW_TFS" "$HEX")
_no_set() { if [[ ! -s "$RUN/sets" ]] && ! grep -q 'secrets set' "$RUN/log"; then return 0; fi; return 1; }
expect_ok "OW.verify: verify printing differ stops at step 1 before any secret is read" chk_stop "$FENCE" overwrite-prd verify-differ 1 "wrapper-differ wrapper_rc=1" 1 "${_ow[@]}"
assert_eq 0 "$(grep -c 'secrets get' "$RUN/log" || true)" "OW.verify.noget: no secret read after the verify stop"
expect_ok "OW.verify.final: verify without its receipt line stops at step 1" chk_stop "$FENCE" overwrite-prd verify-no-final 1 missing-line 1 "${_ow[@]}"
expect_ok "OW.get-fail: a failed get stops at step 3 as source-exit" chk_stop "$FENCE" overwrite-prd get-fail 3 source-exit 3 "${_ow[@]}"
expect_ok "OW.get-fail.noset: the set never ran on the failed get" _no_set
expect_ok "OW.get-fail-secret: the secret's failed get stops at step 3, before either set (no mismatched pair)" chk_stop "$FENCE" overwrite-prd get-fail-secret 3 source-exit 3 "${_ow[@]}"
expect_ok "OW.get-fail-secret.noset: no set ran, so prd keeps its old pair whole" _no_set
expect_ok "OW.shape: a 33-hex access key id stops at step 4 (its check read) as shape" chk_stop "$FENCE" overwrite-prd get-badshape 4 shape 4 "${_ow[@]}"
expect_ok "OW.shape.noset: no set ran on the wrong-shaped value" _no_set
expect_ok "OW.stale: no new activity after both writes is could-not-measure at step 7" chk_stop "$FENCE" overwrite-prd stale-activity 7 "could-not-measure cause=unexpected-line" 9 "${_ow[@]}"
assert_eq 2 "$(grep -c '' "$RUN/sets" || true)" "OW.stale.written: both writes ran; the stop is a read verdict, not a write failure"
expect_ok "OW.one-new: an old entry among the newest two is could-not-measure at step 7 (Q3)" chk_stop "$FENCE" overwrite-prd one-new 7 "could-not-measure cause=unexpected-line" 9 "${_ow[@]}"
expect_ok "OW.other-project: new prd writes of another project do not count (AN-6)" chk_stop "$FENCE" overwrite-prd other-project 7 "could-not-measure cause=unexpected-line" 9 "${_ow[@]}"
# F4: the second write failing (or killed after it committed) leaves prd half-written; the stop names
# the key the first write changed, so it never reads as a clean no-write.
expect_ok "OW.half.fail: the id's failed set stops at step 6 naming the written secret" chk_stop "$FENCE" overwrite-prd set-fail-id 6 "exit rc=1 written=TF_STATE_AWS_SECRET_ACCESS_KEY" 8 "${_ow[@]}"
assert_eq "set TF_STATE_AWS_SECRET_ACCESS_KEY" "$(cut -d' ' -f1,2 "$RUN/sets")" "OW.half.order: the secret is written first and alone (as scripts/r2-mint-receive.py)"
_mk_ok=0
if make_mutant owtimeout 'readonly STEP_TIMEOUT=120' 'readonly STEP_TIMEOUT=2'; then _mk_ok=1; fi
check "$( [[ "$_mk_ok" == 1 ]] && chk_stop "$MUT" overwrite-prd set-hang-id 6 "timeout written=TF_STATE_AWS_SECRET_ACCESS_KEY" 8 "${_ow[@]}" >/dev/null && echo 0 || echo 1)" \
  "OW.half.timeout: a timeout kill of the id's set stops at step 6 naming the written secret"

echo "--- F4: one subcommand, one hold ---"
_census_disable="$(for w in "${CENSUS[@]}"; do render gh workflow disable -R github.com/jikig-ai/soleur "$w"; echo; done)"
chk_happy "$FENCE" copy >/dev/null || true
assert_eq "$_census_disable" "$(grep '^gh workflow disable' "$RUN/log" || true)" "F4.copy: disables exactly the nine CENSUS workflows, drift included"
chk_happy "$FENCE" enable-staged >/dev/null || true
assert_eq 0 "$(grep -c "$DRIFT" "$RUN/log" || true)" "F4.enable-staged: never enables or reads scheduled-terraform-drift.yml (its own hold)"
assert_eq 8 "$(grep -c '^gh workflow enable' "$RUN/log" || true)" "F4.enable-staged.count: enables the eight other CENSUS workflows"
for sub in "${SUBS[@]}"; do
  mapfile -t _a < <(args_for "$sub")
  fence_run "$FENCE" "$sub" "" -- "$sub" "${_a[@]}" --print
  _tools="$(listing_cmds "$RUN/out" | awk '{print $1}' | sort -u | tr '\n' ' ')"
  case "$sub" in
    copy) _want="date doppler gh " ;;
    probe-revoked | verify | overwrite-prd | probe-cross | teardown-config) _want="doppler " ;;
    enable-staged) _want="date gh " ;;
    redispatch) _want="date gh git " ;;
  esac
  assert_eq "$_want" "$_tools" "F4.tools.$sub: the listing uses only the tools of its own hold"
done

echo "--- F5: xtrace refused before any call ---"
for how in x oxtrace shellopts xtracefd; do
  expect_ok "F5.$how: exit 78, zero calls" chk_xtrace "$FENCE" "$how"
done

echo "--- F6: dispatch ---"
expect_ok "F6.unknown: an unknown subcommand prints usage, exit 64, zero calls" chk_usage "$FENCE" bogus "$OLD_TFS" "$NEW_TFS"
expect_ok "F6.empty: no subcommand prints usage, exit 64" chk_usage "$FENCE"
expect_ok "F6.merge: there is no merge subcommand" chk_usage "$FENCE" merge
expect_ok "F6.printonly: --print alone is not a subcommand" chk_usage "$FENCE" --print
expect_ok "F6.copy.argc: copy with one prefix is refused" chk_usage "$FENCE" copy "$OLD_TFS"
expect_ok "F6.copy.shape: a 7-character prefix is refused" chk_usage "$FENCE" copy "${OLD_TFS:0:7}" "$NEW_TFS"
expect_ok "F6.copy.d5: equal old and new prefixes are refused" chk_usage "$FENCE" copy "$OLD_TFS" "$OLD_TFS"
expect_ok "F6.probe-revoked.equal: equal prefixes are refused" chk_usage "$FENCE" probe-revoked "$OLD_TFS" "$OLD_TFS"
expect_ok "F6.verify.hex: a 63-character manifest is refused" chk_usage "$FENCE" verify "$OLD_TFS" "$NEW_TFS" "${HEX:0:63}"
expect_ok "F6.overwrite.receipt: overwrite-prd without the verify receipt is refused (UI-2)" chk_usage "$FENCE" overwrite-prd
expect_ok "F6.overwrite.hex: overwrite-prd with a 63-character manifest is refused" chk_usage "$FENCE" overwrite-prd "$OLD_TFS" "$NEW_TFS" "${HEX:0:63}"
expect_ok "F6.overwrite.argc: overwrite-prd with an extra argument is refused" chk_usage "$FENCE" overwrite-prd "$OLD_TFS" "$NEW_TFS" "$HEX" extra
expect_ok "F6.overwrite.equal: overwrite-prd with equal prefixes is refused" chk_usage "$FENCE" overwrite-prd "$OLD_TFS" "$OLD_TFS" "$HEX"
expect_ok "F6.probe-cross.argc: eight receipts are refused" chk_usage "$FENCE" probe-cross "$NEW_TFS" "$NEW_TIA" "${RECEIPTS[@]:0:8}"
expect_ok "F6.probe-cross.dup: a repeated index is refused" chk_usage "$FENCE" probe-cross "$NEW_TFS" "$NEW_TIA" "${RECEIPTS[@]:0:8}" "${RECEIPTS[0]}"
expect_ok "F6.probe-cross.shape: a malformed receipt is refused" chk_usage "$FENCE" probe-cross "$NEW_TFS" "$NEW_TIA" "${RECEIPTS[@]:0:8}" "9:nothex:1:x"
expect_ok "F6.probe-cross.range: a receipt for index 10 (above SHARED_COUNT) is refused" chk_usage "$FENCE" probe-cross "$NEW_TFS" "$NEW_TIA" "${RECEIPTS[@]:0:8}" "1${RECEIPTS[0]}"
expect_ok "F6.teardown.argc: teardown-config takes no argument" chk_usage "$FENCE" teardown-config extra
expect_ok "F6.enable-staged.receipt: enable-staged without the verify receipt is refused (UI-2)" chk_usage "$FENCE" enable-staged
expect_ok "F6.enable-staged.word: enable-staged with a word other than rollback is refused" chk_usage "$FENCE" enable-staged extra
expect_ok "F6.enable-staged.argc: enable-staged with two arguments is refused" chk_usage "$FENCE" enable-staged "$HEX" rollback
fence_run "$FENCE" enable-staged "" -- enable-staged rollback
check "$( [[ "$RC" == 0 && "$(grep -c '^gh workflow enable' "$RUN/log")" == 8 && ! -s "$RUN/refusals" ]] && echo 0 || echo 1)" \
  "F6.enable-staged.rollback: the Rollback common ending takes the word rollback and enables the eight"
fence_run "$FENCE" none "" -- --help
check "$( [[ "$RC" == 0 && ! -s "$RUN/log" ]] && echo 0 || echo 1)" "F6.help: --help exits 0 and runs nothing"

echo "--- F7: no merge arming anywhere ---"
if [[ -f "$FENCE" ]] && ! grep -qE '(^|[^a-z])pr[[:space:]]+merge|--auto|--squash|dequeue' "$FENCE"; then ok "F7.source: no gh pr merge, --auto, --squash or dequeue in the script"
else ko "F7.source: no gh pr merge, --auto, --squash or dequeue in the script"; fi
_merge_hits=0
for sub in "${SUBS[@]}"; do
  mapfile -t _a < <(args_for "$sub")
  fence_run "$FENCE" "$sub" "" -- "$sub" "${_a[@]}" --print
  if grep -qE '(^| )gh pr |merge' "$RUN/out"; then _merge_hits=$((_merge_hits + 1)); fi
  [[ -s "$RUN/out" ]] || _merge_hits=$((_merge_hits + 1))
done
assert_eq 0 "$_merge_hits" "F7.listings: no --print listing names gh pr or merge"

echo "--- F8: the wrapper's launch shape ---"
expect_ok "F8: every wrapper launch carries the exact env -u ... bash --noprofile --norc -p prefix and runs under -p" chk_env_prefix "$FENCE"
_tail="$(grep -o ' -- .*' "$RUN/log" | sed -n 1p || true)"
assert_eq " -- $(render "${WRAP[@]}") key-prefixes --group shared --reject-key-prefix $OLD_TFS" "$_tail" "F8.first: the first launch is BRANCH_RUN WRAP key-prefixes --group shared"

echo "--- F9: redispatch at main HEAD only (CTO P4-25) ---"
expect_ok "F9.oldsha: a run whose headSha is not the captured main HEAD stops; the next workflow is not dispatched" chk_redispatch_oldsha "$FENCE"
chk_happy "$FENCE" redispatch >/dev/null || true
assert_eq 1 "$(grep -c '^gh workflow run -R github.com/jikig-ai/soleur apply-github-infra.yml ' "$RUN/log" || true)" "F9.dedupe: a workflow named twice is dispatched once"
_bad_disp="$(grep '^gh workflow run ' "$RUN/log" | grep -cvE ' --ref main ' || true)"
assert_eq 0 "$_bad_disp" "F9.ref: every dispatch is --ref main"
assert_eq 0 "$(grep '^gh workflow run ' "$RUN/log" | grep -cE '[0-9a-f]{40}' || true)" "F9.nosha: no dispatch names a sha"
_order="$(awk '/^git ls-remote/{print "head"} /^gh workflow run/{print "run"}' "$RUN/log" | tr '\n' ' ')"
assert_eq "head run head run " "$_order" "F9.order: main HEAD is captured before each dispatch"
assert_eq 2 "$(grep -c '^redispatched workflow=apply-[a-z-]*infra.yml run_id=4242 head_sha='"$HEAD_SHA"'$' "$RUN/out" || true)" \
  "F9.receipt: each dispatch prints its run id and the main HEAD it ran at"
expect_ok "F9.sha-arg: a sha argument is refused" chk_usage "$FENCE" redispatch "$HEAD_SHA"
expect_ok "F9.sha-mixed: a sha among workflow names is refused before any call" chk_usage "$FENCE" redispatch apply-github-infra.yml "$HEAD_SHA"
expect_ok "F9.empty: redispatch with no workflow is refused" chk_usage "$FENCE" redispatch
for w in cf-lb-overlay.yml inngest-provision-rehearsal.yml git-data-rung2-rehearsal.yml "$DRIFT"; do
  expect_ok "F9.dispatch-only.$w: never re-dispatched" chk_usage "$FENCE" redispatch "$w"
done
fence_run "$FENCE" redispatch late -- redispatch apply-github-infra.yml
check "$( [[ "$RC" == 0 && -s "$RUN/sleeps" && "$(grep -c '^gh run list' "$RUN/log")" == 3 ]] && echo 0 || echo 1)" \
  "F9.poll: a run not yet listed is polled for, then accepted at main HEAD (baseline read, then two polls)"
# Q2: the run is chosen by id above the pre-dispatch baseline, never by GitHub's clock against ours.
fence_run "$FENCE" redispatch skew -- redispatch apply-github-infra.yml
check "$( [[ "$RC" == 0 && "$OUT" == *"redispatched workflow=apply-github-infra.yml run_id=4242 head_sha=$HEAD_SHA"* ]] && echo 0 || echo 1)" \
  "F9.skew: a new run GitHub stamps before the local dispatch time is still accepted (local clock ahead)"
expect_ok "F9.noid: a pre-existing run stamped after the local clock is never accepted (local clock behind); no-run" \
  chk_stop "$FENCE" redispatch noid 5 no-run 28 apply-github-infra.yml
assert_eq 0 "$(grep -c '^redispatched' "$RUN/out" || true)" "F9.noid.noreceipt: no redispatch receipt for the old run"


echo "--- AN4: toggles are idempotent across a re-run ---"
fence_run "$FENCE" copy "pre-disabled:apply-github-infra.yml" -- copy "$OLD_TFS" "$NEW_TFS"
check "$( [[ "$RC" == 0 && ! -s "$RUN/refusals" && "$(grep -c '^gh workflow disable' "$RUN/log")" == 8 ]] && echo 0 || echo 1)" \
  "AN4.copy.one: a workflow already disabled is skipped, the other eight are disabled, the copy runs on"
assert_eq "toggle workflow=apply-github-infra.yml already=disabled_manually" "$(grep '^toggle ' "$RUN/out" || true)" \
  "AN4.copy.one.line: the skip is logged as toggle workflow=<w> already=<state>"
_all_pre=""; for w in "${CENSUS[@]}"; do _all_pre+="pre-disabled:$w "; done
fence_run "$FENCE" copy "$_all_pre" -- copy "$OLD_TFS" "$NEW_TFS"
check "$( [[ "$RC" == 0 && ! -s "$RUN/refusals" && "$(grep -c '^gh workflow disable' "$RUN/log" || true)" == 0 && "$(grep -c '^toggle .* already=disabled_manually$' "$RUN/out")" == 9 ]] && echo 0 || echo 1)" \
  "AN4.copy.rerun: copy re-run after the re-gate stop (all nine disabled) skips every disable and completes"
fence_run "$FENCE" enable-staged "pre-active:apply-web-platform-infra.yml" -- enable-staged "$HEX"
check "$( [[ "$RC" == 0 && ! -s "$RUN/refusals" && "$(grep -c '^gh workflow enable' "$RUN/log")" == 7 && "$OUT" == *"toggle workflow=apply-web-platform-infra.yml already=active"* ]] && echo 0 || echo 1)" \
  "AN4.enable.rerun: enable-staged re-run after a partial run skips the already-active workflow and completes"
# Stub fidelity: without the skip, the stub (like gh) fails the disable of an already-disabled workflow.
_mk_ok=0
if make_mutant noskip 'if [[ "$PRINT" != 1 ]] && wf_at_target "$verb"; then' 'if false; then'; then _mk_ok=1; fi
check "$( [[ "$_mk_ok" == 1 ]] && chk_stop "$MUT" copy "pre-disabled:apply-github-infra.yml" 18 "exit rc=1" 18 >/dev/null && echo 0 || echo 1)" \
  "AN4.stub: without the skip, the re-run stops at the already-disabled workflow with exit rc=1 (the stub models gh)"

echo "--- S6: every gh call names the host and the repository ---"
_gh_sites="$(sed -E 's/(^|[[:space:]])#.*$//' "$FENCE" | grep -oE '(^|[[:space:](])gh [a-z]+[^|;)]*' | sed -E 's/^[[:space:](]//' || true)"
_gh_n=0; _gh_bad=0
while IFS= read -r _s; do
  [[ -n "$_s" ]] || continue
  _gh_n=$((_gh_n + 1))
  # shellcheck disable=SC2016  # the source text is matched literally, $REPO_SLUG unexpanded
  if [[ "$_s" == *' -R "github.com/$REPO_SLUG" '* || "$_s" == 'gh api --hostname github.com "repos/$REPO_SLUG/'* ]]; then continue; fi
  echo "    gh call without its host: $_s"; _gh_bad=$((_gh_bad + 1))
done <<<"$_gh_sites"
check "$( [[ "$_gh_n" -ge 7 && "$_gh_bad" == 0 ]] && echo 0 || echo 1)" \
  "S6.source: every gh call site (comments stripped) passes -R \"github.com/\$REPO_SLUG\" or is gh api --hostname github.com repos/\$REPO_SLUG/ ($_gh_n sites, $_gh_bad bad)"
# chk_gh_pinned <script> <sub>: under GH_REPO and GH_HOST aimed elsewhere, the happy run still ends 0,
# every recorded gh argv names jikig-ai/soleur with its host, and every gh call resolved to github.com
# (the stub records the host real gh would use, GH_HOST included, and refuses any other).
chk_gh_pinned() {
  local -a a=()
  mapfile -t a < <(args_for "$2")
  fence_run "$1" "$2" "" env:GH_REPO=evil-org/evil env:GH_HOST=evil.example.invalid -- "$2" "${a[@]}"
  [[ "$RC" == 0 && ! -s "$RUN/refusals" && -s "$RUN/ghhosts" ]] || return 1
  [[ "$(grep -c '' "$RUN/ghhosts")" == "$(grep -c '^gh ' "$RUN/log" || true)" ]] || return 1
  ! grep -qvx 'github.com' "$RUN/ghhosts" || return 1
  [[ "$(grep '^gh ' "$RUN/log" | grep -cvE '^gh ([a-z]+ [a-z]+ -R github\.com/jikig-ai/soleur |api --hostname github\.com repos/jikig-ai/soleur/)' || true)" == 0 ]]
}
_gh_rt_bad=0
for sub in copy enable-staged redispatch; do chk_gh_pinned "$FENCE" "$sub" || _gh_rt_bad=$((_gh_rt_bad + 1)); done
assert_eq 0 "$_gh_rt_bad" "S6.argv: with GH_REPO and GH_HOST set, every gh call names jikig-ai/soleur and resolves to github.com"
_mk_ok=0
if make_mutant ghhost 'gh workflow "$verb" -R "github.com/$REPO_SLUG" "$w"' 'gh workflow "$verb" -R "$REPO_SLUG" "$w"'; then _mk_ok=1; fi
check "$( [[ "$_mk_ok" == 1 ]] && ! chk_gh_pinned "$MUT" copy >/dev/null && grep -qx 'evil.example.invalid' "$RUN/ghhosts" && echo 0 || echo 1)" \
  "S6.host: a toggle with a host-less -R follows GH_HOST, and the stub reds it (the F2 regression)"

echo "--- PERF2: a hung command stops with reason=timeout ---"
_mk_ok=0
if make_mutant shorttimeout 'readonly STEP_TIMEOUT=120' 'readonly STEP_TIMEOUT=2'; then _mk_ok=1; fi
_t0=$SECONDS
check "$( [[ "$_mk_ok" == 1 ]] && chk_stop "$MUT" copy "hang:apply-web-platform-infra.yml" 1 timeout 1 >/dev/null && echo 0 || echo 1)" \
  "PERF2.hang: a gh that hangs (real /usr/bin/sleep 20) at step 1 stops with reason=timeout under a 2 s step deadline"
check "$( (( SECONDS - _t0 < 15 )) && echo 0 || echo 1)" "PERF2.hang.bounded: the stop came within the deadline plus the kill grace, not after the hang"
assert_eq 0 "$(grep -c 'workflow disable' "$RUN/log" || true)" "PERF2.hang.nolater: nothing ran after the timed-out step"

echo "--- Q1: the shared-group size is one constant, equal to the wrapper's copy set ---"
_sc_fence="$(sed -n 's/^readonly SHARED_COUNT=\([0-9][0-9]*\)$/\1/p' "$FENCE")"
_sc_wrap="$(awk '/^readonly -a SHARED_COPY_KEYS=\(/{on=1; next} on && /^\)/{exit} on && /^[[:space:]]*"[^"]+"[[:space:]]*$/{n++} END{print n+0}' "$REPO_ROOT/scripts/r2-state-move.sh")"
check "$( [[ "$_sc_wrap" -ge 1 && "$_sc_fence" == "$_sc_wrap" ]] && echo 0 || echo 1)" \
  "Q1.count: SHARED_COUNT in the fence ($_sc_fence) equals the length of SHARED_COPY_KEYS in scripts/r2-state-move.sh ($_sc_wrap)"
assert_eq 0 "$(sed -E 's/(^|[[:space:]])#.*$//' "$FENCE" | grep -cE '\$# == 11|\[1-9\]\)|for n in 1 2 3|count=9\\ ' || true)" \
  "Q1.literal: no hard-coded nine left in the fence's code (arity, receipt index, loop, copied count)"

echo "--- Q5: the bash floor ---"
assert_eq 1 "$(grep -cxF 'if ((BASH_VERSINFO[0] < 5)); then' "$FENCE" || true)" "Q5.source: the fence carries the wrapper's bash >= 5.0 floor check"
_mk_ok=0
if make_mutant oldbash 'if ((BASH_VERSINFO[0] < 5)); then' 'if ((BASH_VERSINFO[0] < 99)); then'; then _mk_ok=1; fi
fence_run "$MUT" copy "" -- copy "$OLD_TFS" "$NEW_TFS"
check "$( [[ "$_mk_ok" == 1 && "$RC" == 78 && ! -s "$RUN/log" && "$ERR" == *"needs bash >= 5.0"* ]] && echo 0 || echo 1)" \
  "Q5.refuse: under a bash below the floor the fence refuses by name, exit 78, zero calls"
echo "--- FH2: a fake that records nothing must RED ---"
_fh2() {
  local -a a=(); mapfile -t a < <(args_for copy)
  fence_run "$FENCE" copy "" env:R2P4F_NORECORD=1 -- copy "${a[@]}"
  same_lines "$(expected_seq copy)" "$(cat "$RUN/log")" >/dev/null
}
expect_fail "FH2: the exact-sequence check fails when the fakes record nothing" _fh2

echo "--- FH3: runbook parity ---"
_section=""
if [[ -f "$RUNBOOK" ]]; then
  _section="$(awk -v h="$RUNBOOK_SECTION" '$0 == h {on = 1; next} on && /^## / {on = 0} on' "$RUNBOOK")"
  if grep -qxF -- "$RUNBOOK_SECTION" "$RUNBOOK"; then _has_section=1; else _has_section=0; fi
else
  _has_section=0
fi
assert_eq 1 "$_has_section" "FH3.section: the runbook has the section '$RUNBOOK_SECTION'"
_dispatch_set=""
[[ -f "$FENCE" ]] && _dispatch_set="$(sed -nE 's/^  ([a-z][a-z-]*)\) sub_.*/\1/p' "$FENCE" | sort -u | tr '\n' ' ')"
assert_eq "$(printf '%s\n' "${SUBS[@]}" | sort -u | tr '\n' ' ')" "$_dispatch_set" "FH3.dispatch: the script's dispatch set is the plan's eight subcommands"
_named="$(grep -oE 'bash scripts/r2-p4-fence\.sh [a-z][a-z-]*' <<<"$_section" | awk '{print $3}' | sort -u | tr '\n' ' ' || true)"
assert_eq "$_dispatch_set" "$_named" "FH3.named: the subcommands the P4 section names equal the dispatch set"
fence_run "$FENCE" none "" -- --help
_forms_missing=0; _forms=0
while IFS= read -r _form; do
  _forms=$((_forms + 1))
  grep -qF -- "$_form" <<<"$_section" || { echo "    runbook lacks: $_form"; _forms_missing=$((_forms_missing + 1)); }
done < <(sed -nE 's/^  (bash scripts\/r2-p4-fence\.sh .*)$/\1/p' "$RUN/out")
check "$( [[ "$_forms" == 8 && "$_forms_missing" == 0 ]] && echo 0 || echo 1)" \
  "FH3.forms: each of the 8 usage forms from --help appears verbatim in the P4 section ($_forms forms, $_forms_missing missing)"
# No listing line is re-expanded in the section outside a --print excerpt (a line starting step=<k>).
# Exempt: commands the plan also names verbatim as their own single-command hold or Class R read.
_exempt=("$(render "${UTC[@]}")" "gh workflow disable $DRIFT"
  "$(render "${PRD_RUN[@]}" "${WRAP[@]}" probe-legacy --group shared --expect open --reject-key-prefix '<new_tfs_prefix>')"
  "$(render "${BRANCH_RUN[@]}" "${WRAP[@]}" key-prefixes --group shared --reject-key-prefix '<old_tfs_prefix>')"
  "$(render "${BRANCH_RUN[@]}" "${WRAP[@]}" copy-and-prove --group shared --reject-key-prefix '<old_tfs_prefix>' --expect-key-prefix '<new_tfs_prefix>')")
_reexpanded=0
_prose="$(grep -vE '^[[:space:]]*step=[0-9]+ ' <<<"$_section" || true)"
for sub in "${SUBS[@]}"; do
  mapfile -t _a < <(args_for "$sub")
  fence_run "$FENCE" "$sub" "" -- "$sub" "${_a[@]}" --print
  while IFS= read -r _l; do
    _c="${_l#step=* }"
    _c="${_c//$OLD_TFS/<old_tfs_prefix>}"; _c="${_c//$NEW_TFS/<new_tfs_prefix>}"
    _c="${_c//$OLD_TIA/<old_tia_prefix>}"; _c="${_c//$NEW_TIA/<new_tia_prefix>}"; _c="${_c//$HEX/<hex>}"
    _skip=0; for _e in "${_exempt[@]}"; do [[ "$_c" == "$_e" ]] && _skip=1; done
    [[ "$_skip" == 1 || -z "$_prose" ]] && continue
    if grep -qF -- "$_c" <<<"$_prose"; then echo "    re-expanded ($sub): $_c"; _reexpanded=$((_reexpanded + 1)); fi
  done <"$RUN/out"
done
check "$( [[ "$_has_section" == 1 && "$_reexpanded" == 0 ]] && echo 0 || echo 1)" \
  "FH3.single-copy: no subcommand's --print line is re-expanded in the P4 section ($_reexpanded found)"

echo "--- H5: mutants are caught ---"
# Each mutant is a sandbox copy with one property broken; the row's own check must fail on it.
mut_caught() { # <name> <check-fn> <check args...>
  local name="$1"; shift
  if [[ ! -f "$MUT" ]]; then ko "M.$name: mutant built (anchor present)"; return 0; fi
  if "$@" >/dev/null 2>&1; then ko "M.$name: mutant survived"; else ok "M.$name: caught"; fi
}
_mk() { MUT=""; make_mutant "$@" || MUT="$SUITE_ROOT/mut/absent"; }
_mk print 'if [[ "$PRINT" == 1 ]]; then' 'if [[ "$PRINT" == 2 ]]; then'
mut_caught print chk_print_none "$MUT" copy
_mk unexpected 'if accept_line "$chk" "$line"; then' 'if accept_line "$chk" "$line" || true; then'
mut_caught unexpected chk_stop "$MUT" copy canary 43 unexpected-line 43
_mk repo 'step "$verb" toggle 0 -- gh workflow "$verb" -R "github.com/$REPO_SLUG" "$w"' 'step "$verb" toggle 0 -- gh workflow "$verb" "$w"'
mut_caught repo chk_happy "$MUT" copy
_mk verdict 'verdict="$(wrapper_verdict "$chk" "$line")" ||' 'false ||'
mut_caught verdict chk_stop "$MUT" probe-revoked clock 1 "wrapper-error-clock wrapper_rc=2" 1
_mk verifygate '  verify_step "$1" "$2" "$3"
  step activity_base' '  step activity_base'
mut_caught verifygate chk_stop "$MUT" overwrite-prd verify-differ 1 "wrapper-differ wrapper_rc=1" 1 "$OLD_TFS" "$NEW_TFS" "$HEX"
_mk env 'WRAP=(/usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh)' \
  'WRAP=(/usr/bin/bash scripts/r2-state-move.sh)'
mut_caught env chk_env_prefix "$MUT"
_mk xtrace '*x*) builtin printf' '*NOXTRACE*) builtin printf' 'if [[ -n "${BASH_XTRACEFD+x}" ]]; then' 'if false; then'
mut_caught xtrace chk_xtrace "$MUT" x
_mk xtracefd 'if [[ -n "${BASH_XTRACEFD+x}" ]]; then' 'if false; then'
mut_caught xtracefd chk_xtrace "$MUT" xtracefd
_mk default '  *) usage_exit ;;' '  *) sub_copy "${ARGS[@]}" ;;'
mut_caught default chk_usage "$MUT" bogus "$OLD_TFS" "$NEW_TFS"
_mk headsha '[[ "$RUN_SHA" == "$MAIN_HEAD" ]] || stop_at' 'true || stop_at'
mut_caught headsha chk_redispatch_oldsha "$MUT"
_mk staged 'STAGED=("${CENSUS[@]:0:8}")' 'STAGED=("${CENSUS[@]}")'
mut_caught staged chk_happy "$MUT" enable-staged
_mk span 'sub_overwrite_prd() {' 'sub_overwrite_prd() {
  step enable toggle 0 -- gh workflow enable apply-github-infra.yml'
mut_caught span chk_happy "$MUT" overwrite-prd

echo "--- TD2: the fake wrapper speaks only the real wrapper's say formats, mode by mode ---"
# Every say body the fake wrapper printed for mode M (the say log, tagged by mode, over all the
# scenarios above) must be producible by a `say "..."` / `die "..."` format the real
# scripts/r2-state-move.sh reaches in mode M: its top level (key-prefixes lives there; the top level's
# own mode_* dispatch is not followed), plus the function its `shared:M)` / `*:M)` dispatch row runs and
# every function that one calls, transitively. A format's $IDX is ` index=<n>` or nothing, any other
# expansion is one non-space token, the rest is literal. Keyed by mode, a wording change at one site
# reds even when another mode still prints the same words (TD-F1).
_real_wrapper="$REPO_ROOT/scripts/r2-state-move.sh"
fmt_re() {
  printf '%s' "$1" | sed -E -e 's/\$IDX/\x01/g' -e 's/\$\(\([^)]*\)\)/\x02/g' -e 's/\$\{[^}]*\}/\x02/g' \
    -e 's/\$[A-Za-z_][A-Za-z0-9_]*|\$[0-9]/\x02/g' -e 's/[.*^$+?(){}|]/\\&/g' -e 's/\[/\\[/g' -e 's/\]/\\]/g' \
    -e 's/\x01/( index=[0-9]+)?/g' -e 's/\x02/[^ ]*/g'
}
TD2_DIR="$SUITE_ROOT/td2"
assert_fixture_dir "$TD2_DIR"
mkdir -p "$TD2_DIR"
# reach.awk -v root=<function|->: prints the code reachable from the top level plus <root>. Comment
# lines and heredoc bodies are skipped. A call is a defined function's name as a whole word, with - and
# . as word characters (so copy-and-prove is not a call of prove).
cat >"$TD2_DIR/reach.awk" <<'AWK'
hd != "" { if ($0 == hd) hd = ""; next }
/^[[:space:]]*#/ { next }
{
  if (match($0, /<<-?'?[A-Z_]+'?/)) { hd = substr($0, RSTART, RLENGTH); gsub(/[<'-]/, "", hd) }
  if (fn == "" && match($0, /^[a-z_0-9]+\(\) *\{/)) {
    name = substr($0, 1, index($0, "(") - 1); def[name] = 1; body[name] = $0
    if ($0 !~ /\{[[:space:]]*$/ && $0 ~ /\}[[:space:]]*$/) next
    fn = name; next
  }
  if (fn != "") { body[fn] = body[fn] "\n" $0; if ($0 ~ /^\}/) fn = ""; next }
  top = top "\n" $0
}
function refs(s, skipmode,   id) {
  while (match(s, /[-.a-z_0-9]+/)) {
    id = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
    if ((id in def) && !(id in seen) && !(skipmode && id ~ /^mode_/)) { seen[id] = 1; q[++n] = id }
  }
}
END {
  n = 0; refs(top, 1); print top
  if (root != "-") {
    if (!(root in def)) { print "NO-SUCH-ROOT " root > "/dev/stderr"; exit 3 }
    if (!(root in seen)) { seen[root] = 1; q[++n] = root }
  }
  for (i = 1; i <= n; i++) { print body[q[i]]; refs(body[q[i]], 0) }
}
AWK
# td2_root <wrapper> <mode>: the function the wrapper's dispatch runs for <mode> in the shared group;
# `-` (top level only) for key-prefixes, which has no dispatch row; empty when there is none.
td2_root() {
  if [[ "$2" == key-prefixes ]]; then echo -; return 0; fi
  sed -nE "s/^  (shared|\\*):$2\\) (mode_[a-z_]+) ;;\$/\\2/p" "$1" | head -1
}
# td2_formats <wrapper> <root>: one anchored regex per format reachable from <root>.
td2_formats() {
  local f
  while IFS= read -r f; do
    [[ -n "$f" && "$f" != '$@' ]] || continue
    printf '^%s$\n' "$(fmt_re "$f")"
  done < <(awk -v root="$2" -f "$TD2_DIR/reach.awk" "$1" | grep -oE '(^|[^a-z_])(say|die) "[^"]*"' \
    | sed -E 's/^.*(say|die) "(.*)"$/\2/' | sort -u)
}
# td2_known <wrapper> <mode> <body>: some format the wrapper reaches in <mode> produces <body>.
td2_known() {
  local root r; local -a res=()
  root="$(td2_root "$1" "$2")"; [[ -n "$root" ]] || return 1
  mapfile -t res < <(td2_formats "$1" "$root")
  for r in "${res[@]}"; do [[ "$3" =~ $r ]] && return 0; done
  return 1
}
# td2_parity <wrapper>: sets TD2_MODES, TD2_NOROOT, TD2_BODIES, TD2_MINFMT and TD2_UNMATCHED (each
# unmatched body is listed) for the say log against <wrapper>.
td2_parity() {
  local w="$1" m root b r hit; local -a res=()
  TD2_MODES=0; TD2_NOROOT=0; TD2_BODIES=0; TD2_MINFMT=999; TD2_UNMATCHED=0
  for m in $(cut -f1 "$SAYLOG" | sort -u); do
    TD2_MODES=$((TD2_MODES + 1))
    root="$(td2_root "$w" "$m")"
    res=()
    if [[ -n "$root" ]]; then mapfile -t res < <(td2_formats "$w" "$root"); else TD2_NOROOT=$((TD2_NOROOT + 1)); fi
    if ((${#res[@]} < TD2_MINFMT)); then TD2_MINFMT=${#res[@]}; fi
    while IFS= read -r b; do
      TD2_BODIES=$((TD2_BODIES + 1)); hit=0
      for r in "${res[@]}"; do if [[ "$b" =~ $r ]]; then hit=1; break; fi; done
      if ((hit == 0)); then echo "    $m: no real format produces: $b"; TD2_UNMATCHED=$((TD2_UNMATCHED + 1)); fi
    done < <(awk -F'\t' -v m="$m" '$1 == m { print substr($0, length(m) + 2) }' "$SAYLOG" | sort -u)
  done
}
assert_eq "0 1 0 1" "$(tv td2_known "$_real_wrapper" copy-and-prove 'listing ok side=legacy count=10') $(tv td2_known "$_real_wrapper" copy-and-prove 'copied index=1 bogus=1') $(tv td2_known "$_real_wrapper" verify "verified count=9 manifest=$HEX") $(tv td2_known "$_real_wrapper" copy-and-prove "verified count=9 manifest=$HEX")" \
  "TD2.instrument: a real format matches in its mode, a made-up body does not, and verify's receipt is not a copy-and-prove line"
td2_parity "$_real_wrapper"
check "$( [[ "$TD2_MODES" -ge 6 && "$TD2_NOROOT" == 0 && "$TD2_MINFMT" -ge 8 && "$TD2_BODIES" -ge 25 && "$TD2_UNMATCHED" == 0 ]] && echo 0 || echo 1)" \
  "TD2.parity: each of the fake's $TD2_BODIES distinct say bodies over $TD2_MODES modes matches a real format of its own mode ($TD2_NOROOT modes without a dispatch row, fewest formats $TD2_MINFMT, $TD2_UNMATCHED unmatched)"
# td2_mut <name> <line-anchor> <replacement>: a copy of the real wrapper with the one line holding the
# anchor edited, in TD2_MUT; empty when the anchor is not on exactly one line.
td2_mut() {
  local src
  TD2_MUT=""
  [[ "$(grep -cF -- "$2" "$_real_wrapper" || true)" == 1 ]] || return 0
  src="$(cat "$_real_wrapper")"
  assert_fixture_dir "$TD2_DIR"
  TD2_MUT="$TD2_DIR/$1.sh"
  printf '%s\n' "${src/"$2"/"$3"}" >"$TD2_DIR/$1.sh"
}
# Each mutant rewords one site whose words other modes (or the privileged group) still print; keyed
# by mode, each must red. relist() is reached only from the privileged modes, so rewording it leaves
# every shared path's output unchanged and must stay green (the closure does not over-reach).
_td2_mutants=(
  'prove-sha|"$d_sha" == "$O_SHA" ]]; then say "sha256 equal$IDX"|"$d_sha" == "$O_SHA" ]]; then say "sha256 same$IDX"'
  'prove-lineage|    say "lineage equal$IDX"|    say "lineage equal"'
  'copy-count|say "copied count=|say "copied total='
  'copy-listing|if ((fails == 0)); then say "listing unchanged side=legacy"|if ((fails == 0)); then say "listing same side=legacy"'
  'verify-listing|if ((ok == 1)); then say "listing unchanged side=legacy"|if ((ok == 1)); then say "listing same side=legacy"'
  'verify-sha|elif [[ "$s_sha" == "$O_SHA" ]]; then say "sha256 equal$IDX"|elif [[ "$s_sha" == "$O_SHA" ]]; then say "sha256 same$IDX"'
)
for _m in "${_td2_mutants[@]}"; do
  IFS='|' read -r _mn _ma _mr <<<"$_m"
  td2_mut "$_mn" "$_ma" "$_mr"
  if [[ -z "$TD2_MUT" ]]; then ko "TD2.mut.$_mn: anchor on exactly one line of the real wrapper"; continue; fi
  td2_parity "$TD2_MUT" >/dev/null
  check "$( ((TD2_UNMATCHED > 0)) && echo 0 || echo 1)" "TD2.mut.$_mn: rewording that one site reds the per-mode parity ($TD2_UNMATCHED unmatched)"
done
td2_mut relist-only 'then say "listing unchanged side=legacy"; else say "listing equal side=legacy"' 'then say "listing same side=legacy"; else say "listing equal side=legacy"'
if [[ -z "$TD2_MUT" ]]; then ko "TD2.scope: relist anchor on exactly one line of the real wrapper"
else
  td2_parity "$TD2_MUT" >/dev/null
  check "$( [[ "$TD2_UNMATCHED" == 0 && "$(td2_root "$_real_wrapper" copy-and-prove)" == mode_copy_shared ]] && echo 0 || echo 1)" \
    "TD2.scope: rewording relist() (privileged-only) leaves the shared parity green ($TD2_UNMATCHED unmatched)"
fi

echo "--- CZ: the census is re-derived from the tree ---"
# The plan's P2 census command (## Class R Checks, "P2 census"), run on the live worktree read-only.
# Every file it prints must be in the REAL fence's CENSUS or GATE, or in CZ_CLASSES below, which
# mirrors the plan's classes with a reason each. A workflow merged after P2 that inits a copy-set root
# reds here by name instead of running unfenced in the window (coverage consult, review round 1).
_cz_fence="$REPO_ROOT/scripts/r2-p4-fence.sh"
_cz_git="$(command -v git)"
CZ_RE='terraform(\s+-chdir=\S+)?\s+init'
CZ_PATHS=(.github scripts apps plugins/soleur/skills)
# pattern|class|reason. Patterns are bash globs on the repo-relative path.
CZ_CLASSES=(
  '.github/scripts/tf-init-retry.sh|census-helper|called only by apply-web-platform-infra.yml (CENSUS)'
  '.github/workflows/apply-git-data-root-key.yml|excluded|privileged bucket, not this group'
  '.github/workflows/cf-sandbox-trial.yml|excluded|Soleur-native trial root (SHARED_NATIVE_KEYS), workflow_dispatch-only (#9859)'
  '.github/workflows/bastion-host-create.yml|excluded|workflow_call-only from apply-web-platform-infra.yml'
  '.github/workflows/bastion-host-replace.yml|excluded|workflow_call-only from apply-web-platform-infra.yml'
  '.github/workflows/workspaces-luks-recut.yml|excluded|exits before its init'
  '.github/workflows/web1-mgmt-failover.yml|excluded|added post-#13199 P4 (#14137) after apps/web-platform/infra/main.tf moved to Soleur R2 backend; workflow_dispatch-only under environment web-platform-infra-apply (Ref #14081)'
  '.github/workflows/web1-luks-rehearsal.yml|excluded|Soleur-native disposable rehearsal root (SHARED_NATIVE_KEYS, infra/web1-luks-rehearsal), workflow_dispatch-only under environment web-platform-infra-apply (Ref #14081)'
  '.github/workflows/stage0-cpx32-conformance.yml|excluded|Soleur-native disposable Stage-0 cpx32 conformance root (SHARED_NATIVE_KEYS, infra/stage0-cpx32-conformance), workflow_dispatch-only under environment web-platform-infra-apply (Ref #9844, #9859, #14941)'
  '.github/workflows/infra-validation.yml|excluded|validate and test jobs only; the pull_request plan runs in scripts/pr-stateless-plan.sh on a local backend and reads no state (#14331)'
  '.github/workflows/scheduled-zot-restart-loop.yml|excluded|no terraform command, text only'
  '.github/actions/infra-credentials/action.yml|excluded|an output description names init; runs no terraform'
  'apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh|excluded|names init only in its remedy texts (root_uninitialised, output_unreadable); runs terraform version and output, never init (#12158)'
  'apps/web-platform/infra/scripts/relay-inngest-write-token.sh|excluded|names init only in its remedy texts (root_uninitialised, output_unreadable); runs terraform output only, never init (#14331)'
  'scripts/pr-stateless-plan.sh|excluded|inits a copy of the root whose backend is overridden to local and refuses any other; reads no remote state (#14331)'
  'apps/keyward/bin/keyward-admin.ts|attended|Operator-reserved hold'
  'apps/cla-evidence/infra/bootstrap.sh|attended|Operator-reserved hold'
  'apps/web-platform/scripts/bootstrap-live-verify.sh|attended|Operator-reserved hold'
  'scripts/capture-bastion-host-key.sh|attended|Operator-reserved hold'
  'plugins/soleur/skills/provision-*/scripts/provision-*.sh|attended|the three provision scripts'
  '*.test.sh|non-production|test'
  '*.test.js|non-production|test'
  '.github/scripts/test/*|non-production|test'
  'apps/factory-orchestrator/infra/tests/runner-closed-sets.sh|non-production|test (sourced by apps/factory-orchestrator/infra/main.test.sh; its init runs only in throwaway temp-dir copies and fixtures, never against real state)'
  'scripts/web1-ac2-hcloud-wire-proof.py|non-production|test (AC2 Layer 1 loopback HCLOUD_ENDPOINT wire-capture harness; runs terraform init only in throwaway TemporaryDirectory with local state and zero remote/R2 backend; Ref #14081)'
  'apps/web-platform/test/fixtures/destroy-ask-corpus.json|non-production|fixture'
  'apps/web-platform/infra/sentry/README.md|non-production|doc'
  'plugins/soleur/skills/deploy/references/hetzner-setup.md|non-production|doc'
  'plugins/soleur/skills/review/SKILL.md|non-production|doc'
  'plugins/soleur/skills/work/SKILL.md|non-production|doc'
  'plugins/soleur/skills/provider-skills/SKILL.md|non-production|doc (agent guidance for a user project; runs no init here; #14117)'
)
# cz_lists <fence>: "C <wf>" per CENSUS entry and "G <wf>" per GATE entry, parsed from the fence's own
# constants block in a subshell (the suite's oracle CENSUS/GATE above stay untouched).
cz_lists() {
  local blk
  blk="$(sed -n -e '/^CENSUS=(/,/)$/p' -e '/^GATE=(/p' "$1")"
  (
    CENSUS=() GATE=()
    eval "$blk"
    printf 'C %s\n' "${CENSUS[@]}"
    printf 'G %s\n' "${GATE[@]}"
  )
}
# cz_files <root> [--no-index]: the census grep's file set, -backend=false and comment lines dropped.
cz_files() {
  local root="$1" rc=0 out
  shift
  out="$(cd "$root" && "$_cz_git" grep "$@" -n -E "$CZ_RE" -- "${CZ_PATHS[@]}" 2>&1)" || rc=$?
  if ((rc > 1)); then
    printf 'GREP-ERROR rc=%d %s\n' "$rc" "$out"
    return 0
  fi
  [[ -n "$out" ]] || return 0
  grep -vF -- '-backend=false' <<<"$out" |
    awk '{ l = $0; sub(/^[^:]*:[^:]*:/, "", l); if (l ~ /^[[:space:]]*(#|\/\/)/) next; f = $0; sub(/:.*/, "", f); print f }' |
    sort -u
}
# cz_unclassified <fence> <file list>: each file in no class, one per line.
cz_unclassified() {
  local lists f b e pat cls
  lists="$(cz_lists "$1")"
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    cls=""
    if [[ "$f" == .github/workflows/* ]]; then
      b="${f#.github/workflows/}"
      grep -qxF -- "C $b" <<<"$lists" && cls=census
      [[ -z "$cls" ]] && grep -qxF -- "G $b" <<<"$lists" && cls=gate
    fi
    if [[ -z "$cls" ]]; then
      for e in "${CZ_CLASSES[@]}"; do
        pat="${e%%|*}"
        # shellcheck disable=SC2053  # the right side is a glob on purpose
        if [[ "$f" == $pat ]]; then cls="${e#*|}"; cls="${cls%%|*}"; break; fi
      done
    fi
    # The helper class holds only while its one caller is still fenced.
    if [[ "$cls" == census-helper ]] && ! grep -qxF -- "C apply-web-platform-infra.yml" <<<"$lists"; then cls=""; fi
    [[ -n "$cls" ]] || printf '%s\n' "$f"
  done <<<"$2"
}

_cz_lists="$(cz_lists "$_cz_fence")"
check "$( [[ "$(grep -c '^C ' <<<"$_cz_lists")" == 9 && "$(grep -c '^G ' <<<"$_cz_lists")" == 11 ]] && echo 0 || echo 1)" \
  "CZ.parse: CENSUS (9) and GATE (11) parse from the real fence's constants block"
_cz_live="$(cz_files "$REPO_ROOT")"
check "$( grep -q '^GREP-ERROR' <<<"$_cz_live" || ! grep -qxF .github/workflows/apply-web-platform-infra.yml <<<"$_cz_live" && echo 1 || echo 0)" \
  "CZ.grep: the census grep runs on the worktree and sees a CENSUS workflow ($(grep -c . <<<"$_cz_live" || true) files)"
_cz_un="$(cz_unclassified "$_cz_fence" "$_cz_live")"
[[ -z "$_cz_un" ]] || sed 's/^/    unclassified: /' <<<"$_cz_un"
assert_eq "" "$_cz_un" "CZ.classified: every file the census grep prints is in CENSUS, GATE or a plan class"
# Controls on a scratch copy of the grep's file set (plain files, searched with --no-index).
_cz_tree="$SUITE_ROOT/cz-tree"
assert_fixture_dir "$_cz_tree"
mkdir -p "$_cz_tree"
for _p in "${CZ_PATHS[@]}"; do mkdir -p "$_cz_tree/$_p"; done
while IFS= read -r _f; do
  [[ -n "$_f" && "$_f" != GREP-ERROR* ]] || continue
  mkdir -p "$_cz_tree/$(dirname "$_f")"
  cp "$REPO_ROOT/$_f" "$_cz_tree/$_f"
done <<<"$_cz_live"
_cz_clean="$(cz_unclassified "$_cz_fence" "$(cz_files "$_cz_tree" --no-index)")"
assert_eq "" "$_cz_clean" "CZ.control.clean: the scratch copy of the file set classifies with zero misses"
printf 'on: workflow_dispatch\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: terraform -chdir=apps/web-platform/infra/sentry init\n' \
  >"$_cz_tree/.github/workflows/zz-census-probe.yml"
_cz_extra="$(cz_unclassified "$_cz_fence" "$(cz_files "$_cz_tree" --no-index)")"
assert_eq ".github/workflows/zz-census-probe.yml" "$_cz_extra" \
  "CZ.control.extra: one extra workflow running a sentry-root init reds by name"

# --- FH4: floor --------------------------------------------------------------------------------
# The assertion-count floor first: the literal bound and the counter sum sit on the simple-assignment
# lines directly above the `if`, so the vacuity meta-guard (scripts/guard-vacuity-floor.test.sh) can
# build its mutant; it reports by printf + exit 1, never through ok()/ko(). It runs before the one
# FH4 assertion below, so its bound is print_results' N minus that one row.
# shellcheck disable=SC2031  # the real counters; only the I.6 probe ran in a subshell
_fh4_ran=$((PASS + FAIL))
R2P4F_FLOOR_MIN=214
if ((_fh4_ran < R2P4F_FLOOR_MIN)); then
  printf 'FH4: %d assertions ran, floor is %d\n' "$_fh4_ran" "$R2P4F_FLOOR_MIN"
  exit 1
fi
# Then exactly one column-0 `print_results <N>` call, no bare one, and N above R2P4F_FLOOR_MIN.
_self="${BASH_SOURCE[0]}"
_floor_lines="$(grep -cE '^print_results [0-9]+$' "$_self" || true)"
_bare_lines="$(grep -cE '^[[:space:]]*print_results[[:space:]]*$' "$_self" || true)"
_floor_val="$(sed -n 's/^print_results \([0-9][0-9]*\)$/\1/p' "$_self" | head -1)"
_floor_ok=0
if [[ "$_floor_lines" == 1 && "$_bare_lines" == 0 && -n "$_floor_val" ]] && ((_floor_val > R2P4F_FLOOR_MIN)); then
  _floor_ok=1
fi
assert_eq 1 "$_floor_ok" "FH4: one print_results <N> with N > $R2P4F_FLOOR_MIN, no bare call (floored=$_floor_lines bare=$_bare_lines N=${_floor_val:-none})"

print_results 215
