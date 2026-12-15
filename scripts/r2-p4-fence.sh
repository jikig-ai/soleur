#!/usr/bin/env bash
# r2-p4-fence.sh -- the #13199 P4 fence script: one subcommand per Operator hold (CTO P4-18), so each
# owner go is one line. This file is the only copy of every chained command; the runbook shows the
# one-line form, its Expected: lines and failure branches, and points here for the expansion.
#
#   bash scripts/r2-p4-fence.sh <sub> <args> --print   prints the exact commands and runs none
#   bash scripts/r2-p4-fence.sh <sub> <args>           runs them, in order
#
# Plan: the #13199 P4 shared-state move plan, dated 2026-12-14 (Guard 6,
# ## Operator Holds, ## Class R Checks); named without a path so its archive moves no code reference. Suite: plugins/soleur/test/r2-p4-fence.test.sh.
# Runbook: knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md
# (## P4: the shared state group).
#
# Rules this file keeps (each is a Guard 6 row):
#   * every command goes through one runner, `step`, which prints it under --print and runs it
#     otherwise, so the listing and the run cannot drift (F1, F3);
#   * a step's output is read line by line; the first line outside that step's expected set stops
#     the run, exit 1, and is NOT printed. A line outside the wrapper's say grammar (it could carry a
#     value) stops with `reason=unexpected-line` at once. A say-grammar wrapper line is value-free by
#     construction, so the stop names it: `reason=wrapper-<verdict>[-<wrapper reason>] wrapper_rc=<n>`
#     (verdict `mismatch` when the line holds no failure word but is not this step's expected line),
#     after the rest of the wrapper's output is drained unprinted and its exit code collected (F2);
#   * other stops: `reason=exit rc=<n>`, `missing-line`, `timeout` (every command runs under
#     `timeout -k 5`, STEP_TIMEOUT or WRAP_TIMEOUT seconds), `source-exit` / `shape` (overwrite-prd's
#     gated pipe), `no-run` / `head-sha` (redispatch); a stop in overwrite-prd's write-time read, after
#     both writes ran, is `reason=could-not-measure cause=<reason>` and is not a write failure; a stop
#     after overwrite-prd's first write (the secret, then the id, as scripts/r2-mint-receive.py) ends
#     `written=TF_STATE_AWS_SECRET_ACCESS_KEY`: prd holds the new secret with the old id until a re-run;
#   * the wrapper runs only in its launch shape: doppler run --no-fallback ... -- /usr/bin/env -u ...
#     /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh (F8);
#   * every gh call names the host and the repository itself (`-R "github.com/$REPO_SLUG"`, or `gh api
#     --hostname github.com repos/$REPO_SLUG/...`): gh resolves a host-less `-R owner/repo` against
#     GH_HOST, so the host is always spelled out and neither GH_REPO nor GH_HOST can aim a step elsewhere;
#   * a workflow toggle reads the workflow's state first and skips with `toggle workflow=<w>
#     already=<state>` when it is already in the target state: gh disable/enable resolve only workflows
#     in the source state, so a re-run after a partial run would otherwise stop at the first one;
#   * this script prints no credential: overwrite-prd's gated pipe (`|?id`, `|?secret`) holds the
#     `doppler secrets get --plain` output in one subshell-local variable, refuses before any set when
#     the get exits non-zero or the value is not the R2 shape (32 / 64 lowercase hex, as
#     scripts/r2-mint-receive.py), then feeds it to `doppler secrets set` on stdin through the printf
#     builtin; set's stdout is discarded; never argv, never printed, never a file;
#   * merge arming is not here: it stays a soleur:ship act (F7);
#   * redispatch takes workflow names only, dispatches each once with --ref main, and accepts the run
#     only if its id is above every run id listed just before the dispatch and its headSha equals main
#     HEAD captured just before the dispatch (CTO P4-25, F9). No clock is compared.
#
# First statement, before `set`: refuse xtrace (lint-shell-trace-credential-refusal Rule A, #7797).
# The pipe in overwrite-prd carries a live value between two doppler processes; a traced shell
# around it is refused on principle.
# shellcheck disable=SC2317  # the expansion after exit 78 runs only if an imported function shadows exit
case "$-" in
  *x*) builtin printf '[FATAL] refusing to run under xtrace: this script drives live credentials and -x is refused (see #7797)\n' >&2; exit 78; : "${!:?refusal bypassed}" ;;
esac
set -euo pipefail
if [[ -n "${BASH_XTRACEFD+x}" ]]; then
  printf '[FATAL] refusing to run with BASH_XTRACEFD set: this script drives live credentials (see #7797)\n' >&2
  exit 78
fi
# The bash floor, as scripts/r2-state-move.sh: exec_step waits on a process-substitution pid (4.4) and
# the wrapper it launches needs 5.0. BASH_VERSINFO is readonly, so no environment entry can raise it.
if ((BASH_VERSINFO[0] < 5)); then
  printf '[FATAL] refusing to run under bash %s: this script needs bash >= 5.0 (wait on a process-substitution pid)\n' "${BASH_VERSION:-unknown}" >&2
  exit 78
fi
ulimit -c 0

# --- constants (plan ## Operator Holds; a changed census changes this block before any go) ---------
readonly REPO_SLUG="jikig-ai/soleur"
CENSUS=(apply-web-platform-infra.yml apply-deploy-pipeline-fix.yml apply-github-infra.yml
  inngest-provision-rehearsal.yml git-data-rung2-rehearsal.yml cf-lb-overlay.yml key-rotate.yml
  inngest-key-rotate.yml scheduled-terraform-drift.yml)
# The no-in-flight gate also covers the two required-check workflows that stay enabled (CTO P4-6).
GATE=("${CENSUS[@]}" apply-sentry-infra.yml apply-rundevoo-infra.yml)
# enable-staged: every CENSUS workflow except the drift workflow, which is its own hold (enabled
# before the post-merge drift proof); CENSUS lists drift last and apply-web-platform-infra.yml first.
STAGED=("${CENSUS[@]:0:8}")
# redispatch: push-triggered workflows whose only required dispatch input is `reason`. Dispatch-only
# workflows (the rehearsals, cf-lb-overlay, drift) are never re-dispatched; key-rotate.yml and
# inngest-key-rotate.yml need mode/key inputs that name a rotation and are out of scope here.
REDISPATCHABLE=(apply-web-platform-infra.yml apply-deploy-pipeline-fix.yml apply-github-infra.yml
  apply-sentry-infra.yml apply-rundevoo-infra.yml)
readonly REDISPATCH_REASON="reason=13199-p4-post-window-redispatch"
readonly POLL_MAX=24
readonly POLL_SECONDS=5
# The shared group's copy-set size: the length of SHARED_COPY_KEYS in scripts/r2-state-move.sh (the
# suite asserts the two agree). probe-cross's arity, receipt index range and state-meta loop derive
# from it, and so does the copy's `copied count=` line.
readonly SHARED_COUNT=9
# Per-step deadlines (seconds), applied as `timeout -k 5 <n>` inside run_tokens, so the --print
# listing is unchanged. A wrapper launch (copy-and-prove, probe-legacy --poll 300) gets the long one.
readonly STEP_TIMEOUT=120
readonly WRAP_TIMEOUT=1800
# The gated pipe's refusal codes (run_tokens to exec_step): the get exited non-zero, or its value is
# not the R2 shape. Either way nothing was set.
readonly RC_SOURCE=201 RC_SHAPE=202
readonly ID_SHAPE_RE='^[0-9a-f]{32}$'
readonly SECRET_SHAPE_RE='^[0-9a-f]{64}$'
readonly DOPPLER_PROJECT="soleur-infra-privileged"

# shellcheck disable=SC2054  # the commas are inside one argv word: the --only-secrets list
BRANCH_RUN=(doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets
  TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY --)
# shellcheck disable=SC2054  # the commas are inside one argv word: the --only-secrets list
PRD_RUN=(doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets
  TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY --)
# shellcheck disable=SC2054  # the commas are inside one argv word: the --only-secrets list
TIA_RUN=(doppler run --no-fallback -p soleur -c prd_terraform --only-secrets AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY --)
WRAP=(/usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh)
UTC_CMD=(date -u +%Y-%m-%dT%H:%M:%SZ)
# The wrapper mode of the step 6 privileged-bucket scope probe (CTO P4-23, Guard 2 row G26).
readonly SCOPE_MODE="probe-scope"

# Projections: each prints value-free fields only (no token value, no email, no log text).
readonly STATUS_JQ='.[].status'
readonly RUNROWS_JQ='.[]|"\(.databaseId) \(.headSha) \(.createdAt)"'
# The prd-write entries of THIS project, newest first (AN-6): the activity feed is workplace-wide.
# Base: the newest entry's id before the writes. After: the newest two, each `<id> <created_at>`; both
# must differ from the base, so an earlier write cannot stand in for this one (Q3). No clock compared.
readonly ACT_SEL='(if type=="array" then . else (.logs//[]) end)|[.[]|select(((.project//.enclave_project//"")=="'"$DOPPLER_PROJECT"'") and ((.text//"")|test("secrets in prd$")))]'
readonly ACTBASE_JQ="$ACT_SEL"'|.[0:1]|.[]|.id'
readonly ACTIVITY_JQ="$ACT_SEL"'|.[0:2]|.[]|"\(.id) \(.created_at)"'
readonly DRY_AWK='{n++} /soleur-infra-privileged|prd_r2_move_13199/{m++} END{printf "dry_run_files=%d named=%d\n", n, m}'
readonly CLEAN_AWK='END{printf "clean_lines=%d\n", NR}'

readonly TS_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
readonly WL_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z (.+)$'
readonly WORD_RE='^[A-Za-z][A-Za-z0-9-]*$'
readonly KV_RE='^[a-z][a-z0-9_]*=[A-Za-z0-9._:+/=-]{1,128}$'
readonly PREFIX_RE='^[A-Za-z0-9]{8}$'
readonly HEX_RE='^[0-9a-f]{64}$'
# The index range (1..SHARED_COUNT) is checked in sub_probe_cross, not here.
readonly RECEIPT_RE='^([1-9][0-9]{0,2}):([0-9a-f]{64}):([0-9]{1,15}):([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$'
readonly KP_RE='^new_key_prefix=([A-Za-z0-9]{8}) legacy_read_prefix=([A-Za-z0-9]{8})$'
# The shared group always names the index and the etag (the wrapper's `before-boundary$IDX etag=`).
readonly ETAG_RE='^before-boundary index=([0-9]{1,3}) etag=[0-9a-f]{32}(-[0-9]{1,5})?$'
readonly ACTID_RE='^[A-Za-z0-9_-]{1,64}$'
readonly ACTROW_RE='^([A-Za-z0-9_-]{1,64}) [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?Z$'
readonly WFSTATE_RE='^(active|disabled_manually|disabled_inactivity)$'
readonly TOGGLE_RE='^([^[:space:]]{1,4} )?(Enabled|Disabled) [A-Za-z0-9 ._()/-]{1,120}$'
readonly DISPATCH_RE='^([^[:space:]]{1,4} )?Created workflow_dispatch event for [A-Za-z0-9._-]+ at main$'
readonly RUNURL_RE='^https://github\.com/jikig-ai/soleur/actions/runs/[0-9]+$'
readonly ROW_RE='^([0-9]{1,18}) ([0-9a-f]{40}) ([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z)$'
LSR_RE=$'^([0-9a-f]{40})\trefs/heads/main$'
readonly LSR_RE
readonly COUNT_RE='^(dry_run_files=[0-9]+ named=[0-9]+|clean_lines=[0-9]+)$'
# Words that end a step wherever they appear in a wrapper line.
readonly FAIL_WORDS=" differ error refused unknown STILL-OPEN UNEXPECTED-REFUSED UNEXPECTED-OPEN after-boundary "

usage_text() {
  cat <<'USAGE'
usage: one subcommand per Operator hold of #13199 P4; each also takes --print (print the exact
commands, run none).
  bash scripts/r2-p4-fence.sh copy <old_tfs_prefix> <new_tfs_prefix>
  bash scripts/r2-p4-fence.sh probe-revoked <old_tfs_prefix> <old_tia_prefix>
  bash scripts/r2-p4-fence.sh verify <old_tfs_prefix> <new_tfs_prefix> <hex>
  bash scripts/r2-p4-fence.sh overwrite-prd <old_tfs_prefix> <new_tfs_prefix> <hex>
  bash scripts/r2-p4-fence.sh probe-cross <new_tfs_prefix> <new_tia_prefix> <receipt-1> ... <receipt-9>
  bash scripts/r2-p4-fence.sh teardown-config
  bash scripts/r2-p4-fence.sh enable-staged <hex>|rollback
  bash scripts/r2-p4-fence.sh redispatch <workflow-file>...
A prefix is 8 alphanumerics; <hex> is the copy receipt's 64-hex manifest, the one verify printed as
`verified count=9 manifest=<hex>` (overwrite-prd re-runs verify against it first and stops on
anything else; enable-staged takes it, or the word rollback for the Rollback common ending); a
receipt is <index>:<sha256>:<serial>:<lineage> from the copy's `copied index=` line, one per index 1-9.
In a listing, `a |?id b` / `a |?secret b`: a's output is held, a must exit 0 and the value must be
32 / 64 lowercase hex, and only then is it fed to b on stdin; with no b it is a check only.
Output: step=<k> <label> before each command, the command's accepted lines unchanged, then
done sub=<sub> steps=<n>; or stopped sub=<sub> step=<k> reason=<r> and exit 1.
USAGE
}
usage_exit() { usage_text >&2; exit 64; }

# q/render: shell-quote for the listing. A word of safe characters prints bare; anything else is
# single-quoted. The pipeline tokens `|` and `>/dev/null` print bare.
q() {
  local t="$1"
  if [[ "$t" =~ ^[A-Za-z0-9_./:=,@+%-]+$ ]]; then printf '%s' "$t"
  else printf "'%s'" "${t//\'/\'\\\'\'}"; fi
}
render() {
  local out="" t w
  for t in "$@"; do
    case "$t" in
      '|' | '|?id' | '|?secret' | '>/dev/null') w="$t" ;;
      *) w="$(q "$t")" ;;
    esac
    out+="${out:+ }$w"
  done
  printf '%s' "$out"
}

# run_tokens <tokens...>: runs one command, or two joined by a `|` token, with an optional final
# `>/dev/null` token, each under `timeout -k 5 <n>`. A `|?id` / `|?secret` token is the gated pipe
# (see the header). No eval: the tokens are argv. Runs in exec_step's process-substitution subshell.
run_tokens() {
  local -a a=() b=()
  local t piped=0 devnull=0 gate="" tmo="$STEP_TIMEOUT"
  for t in "$@"; do
    case "$t" in
      '|') piped=1 ;;
      '|?id' | '|?secret') piped=1; gate="${t#'|?'}" ;;
      '>/dev/null') devnull=1 ;;
      *)
        [[ "$t" != scripts/r2-state-move.sh ]] || tmo="$WRAP_TIMEOUT"
        if ((piped)); then b+=("$t"); else a+=("$t"); fi ;;
    esac
  done
  local -a ta=(timeout -k 5 "$tmo")
  if [[ -n "$gate" ]]; then
    local v="" rc=0 re="$ID_SHAPE_RE"
    [[ "$gate" == id ]] || re="$SECRET_SHAPE_RE"
    v="$("${ta[@]}" "${a[@]}")" || rc=$?
    if ((rc != 0)); then
      v=""
      if ((rc == 124 || rc == 137)); then return "$rc"; fi
      return "$RC_SOURCE"
    fi
    if [[ ! "$v" =~ $re ]]; then v=""; return "$RC_SHAPE"; fi
    [[ "$rc" =~ ^0$ ]]  # clear BASH_REMATCH, which held the value (rc is 0 here)
    if ((${#b[@]} == 0)); then v=""; return 0; fi
    printf '%s' "$v" | "${ta[@]}" "${b[@]}" >/dev/null || rc=$?
    v=""
    return "$rc"
  fi
  if ((piped && devnull)); then "${ta[@]}" "${a[@]}" | "${ta[@]}" "${b[@]}" >/dev/null
  elif ((piped)); then "${ta[@]}" "${a[@]}" | "${ta[@]}" "${b[@]}"
  elif ((devnull)); then "${ta[@]}" "${a[@]}" >/dev/null
  else "${ta[@]}" "${a[@]}"; fi
}

# stop_at <k> <reason>: the one stop line. In a measure-only step (overwrite-prd's write-time read,
# after both writes ran) every stop is `could-not-measure`, so it is never read as a failed write.
# After overwrite-prd's first write, the line names the key that write changed (WRITTEN).
stop_at() {
  local r="$2"
  [[ "$MEASURE_STEP" != 1 ]] || r="could-not-measure cause=${r%% *}"
  [[ -z "$WRITTEN" ]] || r+=" written=$WRITTEN"
  printf 'stopped sub=%s step=%d reason=%s\n' "$SUB" "$1" "$r"
  exit 1
}
stop_unexpected() {
  local k="$1" fd="$2" pid="$3"
  exec {fd}<&-
  pkill -TERM -P "$pid" 2>/dev/null || true
  kill -TERM "$pid" 2>/dev/null || true
  stop_at "$k" unexpected-line
}

# --- line acceptance -------------------------------------------------------------------------------
# wbody <line>: a wrapper line of the say grammar (timestamp, then verdict words and key=value).
wbody() {
  [[ "$1" =~ $WL_RE ]] || return 1
  BODY="${BASH_REMATCH[1]}"
  read -r -a WORDS <<<"$BODY"
  local w
  for w in "${WORDS[@]}"; do
    [[ "$w" =~ $WORD_RE || "$w" =~ $KV_RE ]] || return 1
    [[ "$FAIL_WORDS" != *" $w "* ]] || return 1
  done
}
# wrapper_verdict <checker> <line>: for a wrapper step's rejected line that is in the say grammar
# (timestamp, then words of WORD_RE / KV_RE only, so value-free), prints the stop reason
# wrapper-<first failure word, lowercased>[-<reason= value>], or wrapper-mismatch when the line holds
# no failure word. Returns 1 for anything else, which stays unexpected-line (AN-3).
wrapper_verdict() {
  case "$1" in keyprefixes | open | refused | copy | verify | statemeta) ;; *) return 1 ;; esac
  [[ "$2" =~ $WL_RE ]] || return 1
  local -a ws=()
  read -r -a ws <<<"${BASH_REMATCH[1]}"
  local w v="" r=""
  for w in "${ws[@]}"; do
    [[ "$w" =~ $WORD_RE || "$w" =~ $KV_RE ]] || return 1
    if [[ -z "$v" && "$FAIL_WORDS" == *" $w "* ]]; then v="$w"; fi
    if [[ -z "$r" && "$w" == reason=* ]]; then r="${w#reason=}"; fi
  done
  v="${v:-mismatch}"
  v="${v,,}"
  r="${r,,}"
  if [[ "$r" =~ ^[a-z0-9-]{1,40}$ ]]; then v+="-$r"; fi
  printf 'wrapper-%s' "$v"
}
# The shared group appends group=shared to its loaded line.
loaded_ok() { [[ "$BODY" == "loaded key_prefix=$EXPECT_LOADED" || "$BODY" == "loaded key_prefix=$EXPECT_LOADED group=shared" ]]; }
first_in() { [[ " $1 " == *" ${WORDS[0]} "* ]]; }

# accept_line <checker> <line>: 0 when the line is in the step's expected set. Sets L_REQ=1 for a
# line that counts toward the step's required minimum.
accept_line() {
  local chk="$1" line="$2"
  case "$chk" in
    status) [[ "$line" == completed ]] ;;
    utc) [[ "$line" =~ $TS_RE ]] && L_REQ=1 ;;
    toggle) [[ -z "$line" || "$line" =~ $TOGGLE_RE ]] ;;
    active) [[ "$line" == active ]] && L_REQ=1 ;;
    keyprefixes)
      wbody "$line" && [[ "$BODY" =~ $KP_RE ]] || return 1
      local new="${BASH_REMATCH[1]}" lr="${BASH_REMATCH[2]}"
      [[ "$new" == "$NEW_TFS" && "$new" != "$OLD_TFS" && "$lr" != "$new" && "$lr" != "$OLD_TFS" ]] && L_REQ=1 ;;
    open)
      wbody "$line" || return 1
      loaded_ok || { [[ "$BODY" == open ]] && L_REQ=1; } ;;
    refused)
      [[ "$line" =~ $WL_RE && "${BASH_REMATCH[1]}" == refused ]] && L_REQ=1 && return 0
      wbody "$line" && loaded_ok ;;
    copy)
      wbody "$line" || return 1
      if [[ "${WORDS[0]}" == loaded ]]; then loaded_ok; return; fi
      first_in "listing validated put sha256 lineage serial copied" || return 1
      if [[ "$BODY" =~ ^copied\ count=$SHARED_COUNT\ manifest=[0-9a-f]{64}$ ]]; then L_REQ=1; fi ;;
    verify)
      # Required: the receipt line for THIS manifest (overwrite-prd gates on it).
      wbody "$line" || return 1
      if [[ "${WORDS[0]}" == loaded ]]; then loaded_ok; return; fi
      first_in "listing sha256 lineage serial manifest verified" || return 1
      if [[ "$BODY" == "verified count=$SHARED_COUNT manifest=$EXPECT_MANIFEST" ]]; then L_REQ=1; fi ;;
    statemeta)
      wbody "$line" || return 1
      loaded_ok && return 0
      [[ "$BODY" =~ $ETAG_RE && "${BASH_REMATCH[1]}" == "$EXPECT_INDEX" ]] && L_REQ=1 ;;
    wfstate) [[ "$line" =~ $WFSTATE_RE ]] && WF_STATE="$line" && L_REQ=1 ;;
    actbase) [[ "$line" =~ $ACTID_RE && -z "$ACT_BASE" ]] && ACT_BASE="$line" ;;
    zero) [[ "$line" == 0 ]] && L_REQ=1 ;;
    slug) [[ "$line" =~ ^[A-Za-z0-9_.-]{1,64}$ ]] ;;
    prdonly) [[ "$line" == prd ]] && L_REQ=1 ;;
    count) [[ "$line" =~ $COUNT_RE ]] && L_REQ=1 ;;
    activity) [[ "$line" =~ $ACTROW_RE && "${BASH_REMATCH[1]}" != "$ACT_BASE" ]] && L_REQ=1 ;;
    lsremote)
      [[ "$line" =~ $LSR_RE && -z "$MAIN_HEAD" ]] || return 1
      MAIN_HEAD="${BASH_REMATCH[1]}"; L_REQ=1 ;;
    dispatch) [[ -z "$line" || "$line" =~ $DISPATCH_RE || "$line" =~ $RUNURL_RE ]] ;;
    baseline)
      # The highest run id listed before the dispatch (Q2: ids, not GitHub's clock against ours).
      [[ "$line" =~ $ROW_RE ]] || return 1
      if ((10#${BASH_REMATCH[1]} > BASE_ID)); then BASE_ID=$((10#${BASH_REMATCH[1]})); fi ;;
    runrows)
      [[ "$line" =~ $ROW_RE ]] || return 1
      # The newest run whose id is above the baseline; gh lists newest first.
      if [[ -z "$RUN_ID" ]] && ((10#${BASH_REMATCH[1]} > BASE_ID)); then
        RUN_ID="${BASH_REMATCH[1]}"; RUN_SHA="${BASH_REMATCH[2]}"; L_REQ=1
      fi ;;
    *) return 1 ;;
  esac
}

# --- the runner ------------------------------------------------------------------------------------
K=0
# step <label> <checker> <min-required> -- <tokens...>: the one runner every command goes through.
step() {
  local label="$1" chk="$2" min="$3"
  shift 3
  [[ "${1:-}" == -- ]] && shift
  K=$((K + 1))
  if [[ "$PRINT" == 1 ]]; then
    printf 'step=%d %s\n' "$K" "$(render "$@")"
    return 0
  fi
  printf 'step=%d %s\n' "$K" "$label"
  exec_step "$K" "$chk" "$min" "$@"
}
# exec_step <k> <checker> <min> <tokens...>: runs the tokens, passes accepted lines through unchanged.
exec_step() {
  local k="$1" chk="$2" min="$3" fd pid line rc=0 seen=0 verdict="" gated=0 t
  shift 3
  for t in "$@"; do [[ "$t" != '|?'* ]] || gated=1; done
  exec {fd}< <(run_tokens "$@")
  pid=$!
  while IFS= read -r -u "$fd" line || [[ -n "$line" ]]; do
    L_REQ=0
    if accept_line "$chk" "$line"; then
      seen=$((seen + L_REQ))
      printf '%s\n' "$line"
      continue
    fi
    verdict="$(wrapper_verdict "$chk" "$line")" || stop_unexpected "$k" "$fd" "$pid"
    # A say-grammar wrapper line: drain the rest unprinted, then collect the wrapper's exit code.
    while IFS= read -r -u "$fd" line || [[ -n "$line" ]]; do line=""; done
    break
  done
  exec {fd}<&-
  wait "$pid" || rc=$?
  [[ -z "$verdict" ]] || stop_at "$k" "$verdict wrapper_rc=$rc"
  if ((rc == 124 || rc == 137)); then stop_at "$k" timeout; fi
  if ((gated && rc == RC_SOURCE)); then stop_at "$k" source-exit; fi
  if ((gated && rc == RC_SHAPE)); then stop_at "$k" shape; fi
  ((rc == 0)) || stop_at "$k" "exit rc=$rc"
  ((seen >= min)) || stop_at "$k" missing-line
}
finish() { [[ "$PRINT" == 1 ]] || printf 'done sub=%s steps=%d\n' "$SUB" "$K"; }

prefix_arg() { [[ "$1" =~ $PREFIX_RE ]] || usage_exit; }
in_list() { local x="$1" y; shift; for y in "$@"; do [[ "$x" == "$y" ]] && return 0; done; return 1; }

# toggle <disable|enable> <workflow>: read the state, then toggle, or skip with an `already=` line when
# the workflow is already in the target state (AN-4: gh resolves only workflows in the source state).
# A skipped toggle still takes its step number, so a run's numbering matches its --print listing.
toggle() {
  local verb="$1" w="$2"
  WF_STATE=""
  step "$verb-state" wfstate 1 -- gh api --hostname github.com "repos/$REPO_SLUG/actions/workflows/$w" --jq .state
  if [[ "$PRINT" != 1 ]] && wf_at_target "$verb"; then
    K=$((K + 1))
    printf 'step=%d %s\n' "$K" "$verb"
    printf 'toggle workflow=%s already=%s\n' "$w" "$WF_STATE"
    return 0
  fi
  step "$verb" toggle 0 -- gh workflow "$verb" -R "github.com/$REPO_SLUG" "$w"
}
wf_at_target() {
  case "$1" in
    disable) [[ "$WF_STATE" == disabled_* ]] ;;
    enable) [[ "$WF_STATE" == active ]] ;;
    *) return 1 ;;
  esac
}
# verify_step <old_tfs> <new_tfs> <hex>: the verify read, required to print this manifest's receipt.
verify_step() {
  EXPECT_LOADED="$2"; EXPECT_MANIFEST="$3"
  step verify verify 1 -- "${BRANCH_RUN[@]}" "${WRAP[@]}" verify --group shared --reject-key-prefix "$1" --expect-key-prefix "$2" --receipt-manifest "$3"
}

# --- subcommands -----------------------------------------------------------------------------------
# copy: plan step 2 (one go). Gate, disable CENSUS, re-gate, key prefixes, control probe, copy.
sub_copy() {
  [[ $# == 2 ]] || usage_exit
  prefix_arg "$1"; prefix_arg "$2"
  [[ "$1" != "$2" ]] || usage_exit
  OLD_TFS="$1"; NEW_TFS="$2"
  local w
  for w in "${GATE[@]}"; do step gate status 0 -- gh run list -R "github.com/$REPO_SLUG" --workflow "$w" --limit 20 --json status --jq "$STATUS_JQ"; done
  step disable_utc utc 1 -- "${UTC_CMD[@]}"
  for w in "${CENSUS[@]}"; do toggle disable "$w"; done
  # Re-read after the disable: a run dispatched between the first read and the disable shows here.
  for w in "${GATE[@]}"; do step gate status 0 -- gh run list -R "github.com/$REPO_SLUG" --workflow "$w" --limit 20 --json status --jq "$STATUS_JQ"; done
  step copy_started utc 1 -- "${UTC_CMD[@]}"
  step key-prefixes keyprefixes 1 -- "${BRANCH_RUN[@]}" "${WRAP[@]}" key-prefixes --group shared --reject-key-prefix "$OLD_TFS"
  EXPECT_LOADED="$OLD_TFS"
  # The step-0 control probe again, byte for byte (a probe takes exactly one prefix flag).
  step control open 1 -- "${PRD_RUN[@]}" "${WRAP[@]}" probe-legacy --group shared --expect open --reject-key-prefix "$NEW_TFS"
  EXPECT_LOADED="$NEW_TFS"
  step copy-and-prove copy 1 -- "${BRANCH_RUN[@]}" "${WRAP[@]}" copy-and-prove --group shared --reject-key-prefix "$OLD_TFS" --expect-key-prefix "$NEW_TFS"
  finish
}

# probe-revoked: plan step 3, after T0. Both old pairs must read refused.
sub_probe_revoked() {
  [[ $# == 2 ]] || usage_exit
  prefix_arg "$1"; prefix_arg "$2"
  [[ "$1" != "$2" ]] || usage_exit
  EXPECT_LOADED="$1"
  step probe-refused refused 1 -- "${PRD_RUN[@]}" "${WRAP[@]}" probe-legacy --group shared --expect refused --expect-key-prefix "$1" --poll 300
  EXPECT_LOADED="$2"
  step probe-refused refused 1 -- "${TIA_RUN[@]}" "${WRAP[@]}" probe-legacy --group shared --pair tier-a --expect refused --expect-key-prefix "$2" --poll 300
  finish
}

# verify: plan step 4, against the newest copy's manifest.
sub_verify() {
  [[ $# == 3 ]] || usage_exit
  prefix_arg "$1"; prefix_arg "$2"
  [[ "$1" != "$2" && "$3" =~ $HEX_RE ]] || usage_exit
  verify_step "$1" "$2" "$3"
  finish
}

# overwrite-prd: plan step 5, gated on the verify receipt (UI-2): verify is re-run first and must
# print `verified count=<n> manifest=<hex>`. Then the activity base, a check-only read of both values
# (a failed or wrong-shaped read stops before either write), the two gated writes, and the write
# times. The writes go secret first, then id, as scripts/r2-mint-receive.py. Each write reads its value
# again, so the second write can still fail or time out after the first committed: that stop ends
# `written=TF_STATE_AWS_SECRET_ACCESS_KEY` (prd holds the new secret with the old id), and a re-run
# of overwrite-prd, which is idempotent, completes the pair.
sub_overwrite_prd() {
  [[ $# == 3 ]] || usage_exit
  prefix_arg "$1"; prefix_arg "$2"
  [[ "$1" != "$2" && "$3" =~ $HEX_RE ]] || usage_exit
  verify_step "$1" "$2" "$3"
  step activity_base actbase 0 -- doppler activity --json '|' jq -r "$ACTBASE_JQ"
  step check-secret none 0 -- doppler secrets get TF_STATE_AWS_SECRET_ACCESS_KEY --plain -p "$DOPPLER_PROJECT" -c prd_r2_move_13199 '|?secret'
  step check-id none 0 -- doppler secrets get TF_STATE_AWS_ACCESS_KEY_ID --plain -p "$DOPPLER_PROJECT" -c prd_r2_move_13199 '|?id'
  step overwrite none 0 -- doppler secrets get TF_STATE_AWS_SECRET_ACCESS_KEY --plain -p "$DOPPLER_PROJECT" -c prd_r2_move_13199 \
    '|?secret' doppler secrets set TF_STATE_AWS_SECRET_ACCESS_KEY -p "$DOPPLER_PROJECT" -c prd --silent '>/dev/null'
  [[ "$PRINT" == 1 ]] || WRITTEN=TF_STATE_AWS_SECRET_ACCESS_KEY
  step overwrite none 0 -- doppler secrets get TF_STATE_AWS_ACCESS_KEY_ID --plain -p "$DOPPLER_PROJECT" -c prd_r2_move_13199 \
    '|?id' doppler secrets set TF_STATE_AWS_ACCESS_KEY_ID -p "$DOPPLER_PROJECT" -c prd --silent '>/dev/null'
  # Both writes ran: a stop from here on is could-not-measure (re-run the read), not a write failure.
  WRITTEN=""
  MEASURE_STEP=1
  step write_times activity 2 -- doppler activity --json '|' jq -r "$ACTIVITY_JQ"
  MEASURE_STEP=0
  finish
}

# probe-cross: plan step 6. Cross-probes, state-meta per index, and the scope probe.
sub_probe_cross() {
  (($# == SHARED_COUNT + 2)) || usage_exit
  prefix_arg "$1"; prefix_arg "$2"
  [[ "$1" != "$2" ]] || usage_exit
  local new_tfs="$1" new_tia="$2" r n
  shift 2
  local -a sha=() ser=() lin=()
  for r in "$@"; do
    [[ "$r" =~ $RECEIPT_RE ]] || usage_exit
    n="${BASH_REMATCH[1]}"
    ((n >= 1 && n <= SHARED_COUNT)) || usage_exit
    [[ -z "${sha[n]:-}" ]] || usage_exit
    sha[n]="${BASH_REMATCH[2]}"; ser[n]="${BASH_REMATCH[3]}"; lin[n]="${BASH_REMATCH[4]}"
  done
  EXPECT_LOADED="$new_tfs"
  step probe-cross refused 1 -- "${PRD_RUN[@]}" "${WRAP[@]}" probe-legacy --group shared --expect refused --expect-key-prefix "$new_tfs" --positive-control soleur
  EXPECT_LOADED="$new_tia"
  step probe-cross refused 1 -- "${TIA_RUN[@]}" "${WRAP[@]}" probe-legacy --group shared --pair tier-a --expect refused --expect-key-prefix "$new_tia" --positive-control soleur
  EXPECT_LOADED="$new_tfs"
  for ((n = 1; n <= SHARED_COUNT; n++)); do
    EXPECT_INDEX="$n"
    step state-meta statemeta 1 -- "${PRD_RUN[@]}" "${WRAP[@]}" state-meta --group shared --side soleur --object "$n" \
      --expect-key-prefix "$new_tfs" --receipt-sha256 "${sha[n]}" --receipt-serial "${ser[n]}" --receipt-lineage "${lin[n]}"
  done
  step scope-probe refused 1 -- "${PRD_RUN[@]}" "${WRAP[@]}" "$SCOPE_MODE" --group shared --expect-key-prefix "$new_tfs"
  EXPECT_LOADED="$new_tia"
  step scope-probe refused 1 -- "${TIA_RUN[@]}" "${WRAP[@]}" "$SCOPE_MODE" --group shared --pair tier-a --expect-key-prefix "$new_tia"
  finish
}

# teardown-config: plan step 7 (P3 runbook step 14 as corrected). D4 reads, delete, listing, clean.
sub_teardown_config() {
  [[ $# == 0 ]] || usage_exit
  step d4-branch zero 1 -- doppler configs tokens -p soleur-infra-privileged -c prd_r2_move_13199 --json '|' jq length
  step d4-prd slug 0 -- doppler configs tokens -p soleur-infra-privileged -c prd --json '|' jq -r '.[].slug'
  step config-delete none 0 -- doppler configs delete prd_r2_move_13199 -p soleur-infra-privileged --yes '>/dev/null'
  step configs prdonly 1 -- doppler configs -p soleur-infra-privileged --json '|' jq -r '.[].name'
  step clean-dry-run count 1 -- doppler run clean --dry-run --all '|' awk "$DRY_AWK"
  step clean count 1 -- doppler run clean --all '|' awk "$CLEAN_AWK"
  finish
}

# enable-staged: plan step 9.7 (and the Rollback common ending). The eight non-drift CENSUS
# workflows, apply-web-platform-infra.yml first; each re-read as active; then enable_utc. Takes the
# verify receipt's <hex> (UI-2), or the word rollback for the Rollback common ending, where no copy
# was verified; anything else, or nothing, is refused.
sub_enable_staged() {
  [[ $# == 1 ]] || usage_exit
  [[ "$1" =~ $HEX_RE || "$1" == rollback ]] || usage_exit
  local w
  for w in "${STAGED[@]}"; do toggle enable "$w"; done
  for w in "${STAGED[@]}"; do step state active 1 -- gh api --hostname github.com "repos/$REPO_SLUG/actions/workflows/$w" --jq .state; done
  step enable_utc utc 1 -- "${UTC_CMD[@]}"
  finish
}

# redispatch: plan step 10 (CTO P4-25). Names only, de-duplicated, once each at main HEAD.
sub_redispatch() {
  [[ $# -ge 1 ]] || usage_exit
  local -a wfs=()
  local w tries
  for w in "$@"; do
    in_list "$w" "${REDISPATCHABLE[@]}" || usage_exit
    in_list "$w" "${wfs[@]}" || wfs+=("$w")
  done
  local -a list=()
  for w in "${wfs[@]}"; do
    # shellcheck disable=SC2054  # the commas are inside one argv word: the --json field list
    list=(gh run list -R "github.com/$REPO_SLUG" --workflow "$w" --branch main --event workflow_dispatch --limit 5 --json databaseId,headSha,createdAt --jq "$RUNROWS_JQ")
    MAIN_HEAD=""
    step main-head lsremote 1 -- git ls-remote origin refs/heads/main
    step dispatch_utc utc 1 -- "${UTC_CMD[@]}"
    # The run ids that exist before the dispatch; the accepted run's id must be above all of them.
    BASE_ID=0
    step baseline baseline 0 -- "${list[@]}"
    step dispatch dispatch 0 -- gh workflow run -R "github.com/$REPO_SLUG" "$w" --ref main -f "$REDISPATCH_REASON"
    RUN_ID=""; RUN_SHA=""
    step run runrows 0 -- "${list[@]}"
    [[ "$PRINT" == 1 ]] && continue
    tries=1
    while [[ -z "$RUN_ID" ]]; do
      ((tries < POLL_MAX)) || stop_at "$K" no-run
      sleep "$POLL_SECONDS"
      tries=$((tries + 1))
      exec_step "$K" runrows 0 "${list[@]}"
    done
    [[ "$RUN_SHA" == "$MAIN_HEAD" ]] || stop_at "$K" head-sha
    printf 'redispatched workflow=%s run_id=%s head_sha=%s\n' "$w" "$RUN_ID" "$RUN_SHA"
  done
  finish
}

# --- dispatch --------------------------------------------------------------------------------------
[[ $# -ge 1 ]] || usage_exit
SUB="$1"
shift
PRINT=0
ARGS=()
for a in "$@"; do
  if [[ "$a" == --print ]]; then PRINT=1; else ARGS+=("$a"); fi
done
OLD_TFS="" NEW_TFS="" EXPECT_LOADED="" EXPECT_INDEX="" EXPECT_MANIFEST="" MAIN_HEAD="" RUN_ID="" RUN_SHA="" BODY="" L_REQ=0
WF_STATE="" ACT_BASE="" BASE_ID=0 MEASURE_STEP=0 WRITTEN=""
WORDS=()
# The wrapper path is relative (scripts/r2-state-move.sh): run from the checkout this file is in.
cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

case "$SUB" in
  copy) sub_copy "${ARGS[@]}" ;;
  probe-revoked) sub_probe_revoked "${ARGS[@]}" ;;
  verify) sub_verify "${ARGS[@]}" ;;
  overwrite-prd) sub_overwrite_prd "${ARGS[@]}" ;;
  probe-cross) sub_probe_cross "${ARGS[@]}" ;;
  teardown-config) sub_teardown_config "${ARGS[@]}" ;;
  enable-staged) sub_enable_staged "${ARGS[@]}" ;;
  redispatch) sub_redispatch "${ARGS[@]}" ;;
  -h | --help) usage_text ;;
  *) usage_exit ;;
esac
