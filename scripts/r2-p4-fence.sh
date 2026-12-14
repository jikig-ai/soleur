#!/usr/bin/env bash
# r2-p4-fence.sh -- the #13199 P4 fence script: one subcommand per Operator hold (CTO P4-18), so each
# owner go is one line. This file is the only copy of every chained command; the runbook shows the
# one-line form, its Expected: lines and failure branches, and points here for the expansion.
#
#   bash scripts/r2-p4-fence.sh <sub> <args> --print   prints the exact commands and runs none
#   bash scripts/r2-p4-fence.sh <sub> <args>           runs them, in order
#
# Plan: knowledge-base/project/plans/2026-12-14-infra-r2-p4-shared-state-move-plan.md (Guard 6,
# ## Operator Holds, ## Class R Checks). Suite: plugins/soleur/test/r2-p4-fence.test.sh.
# Runbook: knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md
# (## P4: the shared state group).
#
# Rules this file keeps (each is a Guard 6 row):
#   * every command goes through one runner, `step`, which prints it under --print and runs it
#     otherwise, so the listing and the run cannot drift (F1, F3);
#   * a step's output is read line by line; the first line outside that step's expected set stops
#     the run with `stopped sub=<sub> step=<k> reason=unexpected-line`, exit 1, and is NOT printed
#     (it could carry a value); a non-zero exit or a missing expected line stops it the same way (F2);
#   * the wrapper runs only in its launch shape: doppler run --no-fallback ... -- /usr/bin/env -u ...
#     /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh (F8);
#   * this script binds no credential: values move from `doppler secrets get --plain` to
#     `doppler secrets set` through a pipe, whose stdout is discarded; never argv, never a variable;
#   * merge arming is not here: it stays a soleur:ship act (F7);
#   * redispatch takes workflow names only, dispatches each once with --ref main, and accepts the run
#     only if its headSha equals main HEAD captured just before the dispatch (CTO P4-25, F9).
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
readonly ACTIVITY_JQ='(if type=="array" then . else (.logs//[]) end)|[.[]|select((.text//"")|test("secrets in prd$"))|.created_at]|.[0:2]|.[]'
readonly DRY_AWK='{n++} /soleur-infra-privileged|prd_r2_move_13199/{m++} END{printf "dry_run_files=%d named=%d\n", n, m}'
readonly CLEAN_AWK='END{printf "clean_lines=%d\n", NR}'

readonly TS_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
readonly MS_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?Z$'
readonly WL_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z (.+)$'
readonly WORD_RE='^[A-Za-z][A-Za-z0-9-]*$'
readonly KV_RE='^[a-z][a-z0-9_]*=[A-Za-z0-9._:+/=-]{1,128}$'
readonly PREFIX_RE='^[A-Za-z0-9]{8}$'
readonly HEX_RE='^[0-9a-f]{64}$'
readonly RECEIPT_RE='^([1-9]):([0-9a-f]{64}):([0-9]{1,15}):([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$'
readonly KP_RE='^new_key_prefix=([A-Za-z0-9]{8}) legacy_read_prefix=([A-Za-z0-9]{8})$'
readonly ETAG_RE='^before-boundary( index=([0-9]{1,3}))?( etag=[0-9a-f]{32}(-[0-9]{1,5})?)?$'
readonly TOGGLE_RE='^([^[:space:]]{1,4} )?(Enabled|Disabled) [A-Za-z0-9 ._()/-]{1,120}$'
readonly DISPATCH_RE='^([^[:space:]]{1,4} )?Created workflow_dispatch event for [A-Za-z0-9._-]+ at main$'
readonly RUNURL_RE='^https://github\.com/jikig-ai/soleur/actions/runs/[0-9]+$'
readonly ROW_RE='^([0-9]{1,20}) ([0-9a-f]{40}) ([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z)$'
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
  bash scripts/r2-p4-fence.sh overwrite-prd
  bash scripts/r2-p4-fence.sh probe-cross <new_tfs_prefix> <new_tia_prefix> <receipt-1> ... <receipt-9>
  bash scripts/r2-p4-fence.sh teardown-config
  bash scripts/r2-p4-fence.sh enable-staged
  bash scripts/r2-p4-fence.sh redispatch <workflow-file>...
A prefix is 8 alphanumerics; <hex> is the copy receipt's 64-hex manifest; a receipt is
<index>:<sha256>:<serial>:<lineage> from the copy's `copied index=` line, one per index 1-9.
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
      '|' | '>/dev/null') w="$t" ;;
      *) w="$(q "$t")" ;;
    esac
    out+="${out:+ }$w"
  done
  printf '%s' "$out"
}

# run_tokens <tokens...>: runs one command, or two joined by a `|` token, with an optional final
# `>/dev/null` token. No eval: the tokens are argv.
run_tokens() {
  local -a a=() b=()
  local t piped=0 devnull=0
  for t in "$@"; do
    case "$t" in
      '|') piped=1 ;;
      '>/dev/null') devnull=1 ;;
      *) if ((piped)); then b+=("$t"); else a+=("$t"); fi ;;
    esac
  done
  if ((piped && devnull)); then "${a[@]}" | "${b[@]}" >/dev/null
  elif ((piped)); then "${a[@]}" | "${b[@]}"
  elif ((devnull)); then "${a[@]}" >/dev/null
  else "${a[@]}"; fi
}

stop_at() { printf 'stopped sub=%s step=%d reason=%s\n' "$SUB" "$1" "$2"; exit 1; }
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
# The shared group appends group=shared to its loaded line.
loaded_ok() { [[ "$BODY" == "loaded key_prefix=$EXPECT_LOADED" || "$BODY" == "loaded key_prefix=$EXPECT_LOADED group=shared" ]]; }
first_in() { [[ " $1 " == *" ${WORDS[0]} "* ]]; }

# accept_line <checker> <line>: 0 when the line is in the step's expected set. Sets L_REQ=1 for a
# line that counts toward the step's required minimum.
accept_line() {
  local chk="$1" line="$2"
  case "$chk" in
    status) [[ "$line" == completed ]] ;;
    utc) [[ "$line" =~ $TS_RE ]] && LAST_UTC="$line" && L_REQ=1 ;;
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
      if [[ "$BODY" =~ ^copied\ count=9\ manifest=[0-9a-f]{64}$ ]]; then L_REQ=1; fi ;;
    verify)
      wbody "$line" || return 1
      if [[ "${WORDS[0]}" == loaded ]]; then loaded_ok; return; fi
      first_in "listing sha256 lineage serial manifest verified" || return 1
      if [[ "$BODY" =~ ^listing\ unchanged( |$) ]]; then L_REQ=1; fi ;;
    statemeta)
      wbody "$line" || return 1
      loaded_ok && return 0
      [[ "$BODY" =~ $ETAG_RE ]] || return 1
      [[ -z "${BASH_REMATCH[2]}" || "${BASH_REMATCH[2]}" == "$EXPECT_INDEX" ]] && L_REQ=1 ;;
    zero) [[ "$line" == 0 ]] && L_REQ=1 ;;
    slug) [[ "$line" =~ ^[A-Za-z0-9_.-]{1,64}$ ]] ;;
    prdonly) [[ "$line" == prd ]] && L_REQ=1 ;;
    count) [[ "$line" =~ $COUNT_RE ]] && L_REQ=1 ;;
    activity) [[ "$line" =~ $MS_RE ]] && L_REQ=1 ;;
    lsremote)
      [[ "$line" =~ $LSR_RE && -z "$MAIN_HEAD" ]] || return 1
      MAIN_HEAD="${BASH_REMATCH[1]}"; L_REQ=1 ;;
    dispatch) [[ -z "$line" || "$line" =~ $DISPATCH_RE || "$line" =~ $RUNURL_RE ]] ;;
    runrows)
      [[ "$line" =~ $ROW_RE ]] || return 1
      # The newest run created at or after the dispatch time; gh lists newest first.
      if [[ -z "$RUN_ID" && ! "${BASH_REMATCH[3]}" < "$LAST_UTC" ]]; then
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
  local k="$1" chk="$2" min="$3" fd pid line rc=0 seen=0
  shift 3
  exec {fd}< <(run_tokens "$@")
  pid=$!
  while IFS= read -r -u "$fd" line || [[ -n "$line" ]]; do
    L_REQ=0
    accept_line "$chk" "$line" || stop_unexpected "$k" "$fd" "$pid"
    seen=$((seen + L_REQ))
    printf '%s\n' "$line"
  done
  exec {fd}<&-
  wait "$pid" || rc=$?
  ((rc == 0)) || stop_at "$k" exit
  ((seen >= min)) || stop_at "$k" missing-line
}
finish() { [[ "$PRINT" == 1 ]] || printf 'done sub=%s steps=%d\n' "$SUB" "$K"; }

prefix_arg() { [[ "$1" =~ $PREFIX_RE ]] || usage_exit; }
in_list() { local x="$1" y; shift; for y in "$@"; do [[ "$x" == "$y" ]] && return 0; done; return 1; }

# --- subcommands -----------------------------------------------------------------------------------
# copy: plan step 2 (one go). Gate, disable CENSUS, re-gate, key prefixes, control probe, copy.
sub_copy() {
  [[ $# == 2 ]] || usage_exit
  prefix_arg "$1"; prefix_arg "$2"
  [[ "$1" != "$2" ]] || usage_exit
  OLD_TFS="$1"; NEW_TFS="$2"
  local w
  for w in "${GATE[@]}"; do step gate status 0 -- gh run list --workflow "$w" --limit 20 --json status --jq "$STATUS_JQ"; done
  step disable_utc utc 1 -- "${UTC_CMD[@]}"
  for w in "${CENSUS[@]}"; do step disable toggle 0 -- gh workflow disable "$w"; done
  # Re-read after the disable: a run dispatched between the first read and the disable shows here.
  for w in "${GATE[@]}"; do step gate status 0 -- gh run list --workflow "$w" --limit 20 --json status --jq "$STATUS_JQ"; done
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
  EXPECT_LOADED="$2"
  step verify verify 1 -- "${BRANCH_RUN[@]}" "${WRAP[@]}" verify --group shared --reject-key-prefix "$1" --expect-key-prefix "$2" --receipt-manifest "$3"
  finish
}

# overwrite-prd: plan step 5. prd TF_STATE_AWS_* from the branch config, by pipe; then write times.
sub_overwrite_prd() {
  [[ $# == 0 ]] || usage_exit
  local n
  for n in TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY; do
    step overwrite none 0 -- doppler secrets get "$n" --plain -p soleur-infra-privileged -c prd_r2_move_13199 \
      '|' doppler secrets set "$n" -p soleur-infra-privileged -c prd --silent '>/dev/null'
  done
  step write_times activity 2 -- doppler activity --json '|' jq -r "$ACTIVITY_JQ"
  finish
}

# probe-cross: plan step 6. Cross-probes, state-meta per index, and the scope probe.
sub_probe_cross() {
  [[ $# == 11 ]] || usage_exit
  prefix_arg "$1"; prefix_arg "$2"
  [[ "$1" != "$2" ]] || usage_exit
  local new_tfs="$1" new_tia="$2" r n
  shift 2
  local -a sha=() ser=() lin=()
  for r in "$@"; do
    [[ "$r" =~ $RECEIPT_RE ]] || usage_exit
    n="${BASH_REMATCH[1]}"
    [[ -z "${sha[n]:-}" ]] || usage_exit
    sha[n]="${BASH_REMATCH[2]}"; ser[n]="${BASH_REMATCH[3]}"; lin[n]="${BASH_REMATCH[4]}"
  done
  EXPECT_LOADED="$new_tfs"
  step probe-cross refused 1 -- "${PRD_RUN[@]}" "${WRAP[@]}" probe-legacy --group shared --expect refused --expect-key-prefix "$new_tfs" --positive-control soleur
  EXPECT_LOADED="$new_tia"
  step probe-cross refused 1 -- "${TIA_RUN[@]}" "${WRAP[@]}" probe-legacy --group shared --pair tier-a --expect refused --expect-key-prefix "$new_tia" --positive-control soleur
  EXPECT_LOADED="$new_tfs"
  for n in 1 2 3 4 5 6 7 8 9; do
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
# workflows, apply-web-platform-infra.yml first; each re-read as active; then enable_utc.
sub_enable_staged() {
  [[ $# == 0 ]] || usage_exit
  local w
  for w in "${STAGED[@]}"; do step enable toggle 0 -- gh workflow enable "$w"; done
  for w in "${STAGED[@]}"; do step state active 1 -- gh api "repos/$REPO_SLUG/actions/workflows/$w" --jq .state; done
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
  for w in "${wfs[@]}"; do
    MAIN_HEAD=""
    step main-head lsremote 1 -- git ls-remote origin refs/heads/main
    step dispatch_utc utc 1 -- "${UTC_CMD[@]}"
    step dispatch dispatch 0 -- gh workflow run "$w" --ref main -f "$REDISPATCH_REASON"
    RUN_ID=""; RUN_SHA=""
    # shellcheck disable=SC2054  # the commas are inside one argv word: the --json field list
    local -a list=(gh run list --workflow "$w" --branch main --event workflow_dispatch --limit 5 --json databaseId,headSha,createdAt --jq "$RUNROWS_JQ")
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
OLD_TFS="" NEW_TFS="" EXPECT_LOADED="" EXPECT_INDEX="" LAST_UTC="" MAIN_HEAD="" RUN_ID="" RUN_SHA="" BODY="" L_REQ=0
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
