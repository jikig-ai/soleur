#!/usr/bin/env bash
# deploy-window-start.sh — resolve the post-deploy window start epoch (UTC seconds) for a
# merged commit SHA: the completion timestamp of the latest `verify-peer-deploy` job on the
# web-platform-release deploy arm that delivered that commit (#14839-10).
#
# Why not commit time + 45m? Under a merge queue, the squash commit timestamp is when the PR
# joined the queue — potentially hours before merge and deploy — so events from the previous
# release leak into the post-deploy window.
#
# Sourceable AND directly executable:
#   source "$REPO_ROOT/scripts/lib/deploy-window-start.sh"
#   rc=0; floor_s="$(deploy_window_start_epoch "$MERGE_SHA")" || rc=$?
#   -- or --
#   floor_s="$(bash "$REPO_ROOT/scripts/lib/deploy-window-start.sh" "$MERGE_SHA")"
#
# No top-level `set -e` (sourcing callers like probes running `set -uo pipefail` keep their
# own errexit setting) and zero tempfiles (caller traps are never touched).
#
# Exit / return codes (fail-closed — NEVER guesses from commit time):
#   0  stdout holds integer UTC epoch (> 1700000000) of completed+succeeded verify-peer-deploy
#   2  NOT YET — deploy arm or verify-peer-deploy is still pending / in progress
#   3  CANNOT ESTABLISH — invalid SHA, missing deps/GH_TOKEN, failed/absent deploy or job,
#      API error, malformed timestamp, or expired Actions logs (90-day retention ceiling)
#  78  refused to run under xtrace with GH_TOKEN set (see #7797)

case "$-" in
  *x*)
    if [ -n "${GH_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to trace with GH_TOKEN set (see #7797)\n' >&2
      return 78 2>/dev/null || exit 78
    fi
    ;;
esac

# deploy_window_start_epoch <40-hex-commit-sha>
#   Optional env overrides (primarily for tests):
#     DEPLOY_ARM_SH  path to deploy-arm.sh (default: $REPO_ROOT/plugins/soleur/scripts/deploy-arm.sh)
#     GH_REPO        owner/repo override for `gh api` (default: {owner}/{repo})
deploy_window_start_epoch() {
  case "$-" in
    *x*)
      if [ -n "${GH_TOKEN:+x}" ]; then
        printf '[FATAL] refusing to trace with GH_TOKEN set (see #7797)\n' >&2
        return 78
      fi
      ;;
  esac

  local sha="${1:-}"
  if [[ ! "$sha" =~ ^[0-9a-fA-F]{40}$ ]]; then
    printf 'deploy-window-start: invalid commit SHA (expected 40-hex): %s\n' "$sha" >&2
    return 3
  fi
  sha="${sha,,}"

  if ! command -v gh >/dev/null 2>&1; then
    printf 'deploy-window-start: gh CLI not found\n' >&2
    return 3
  fi
  if ! command -v jq >/dev/null 2>&1; then
    printf 'deploy-window-start: jq not found\n' >&2
    return 3
  fi
  if [[ -z "${GH_TOKEN:+x}" ]]; then
    printf 'deploy-window-start: GH_TOKEN is not set\n' >&2
    return 3
  fi

  local repo_slug="${GH_REPO:-}"
  if [[ -z "$repo_slug" ]]; then
    repo_slug='{owner}/{repo}'
  fi
  local repo_slug_re='^(\{owner\}/\{repo\}|[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)$'
  if [[ ! "$repo_slug" =~ $repo_slug_re ]] \
    || [[ "$repo_slug" == ./* || "$repo_slug" == ../* || "$repo_slug" == */. || "$repo_slug" == */.. ]]; then
    printf 'deploy-window-start: invalid GH_REPO slug: %s\n' "$repo_slug" >&2
    return 3
  fi

  local repo_root="${REPO_ROOT:-}"
  if [[ -z "$repo_root" ]]; then
    repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." 2>/dev/null && pwd)" || {
      printf 'deploy-window-start: cannot resolve repository root\n' >&2
      return 3
    }
  fi
  local deploy_arm_sh="${DEPLOY_ARM_SH:-$repo_root/plugins/soleur/scripts/deploy-arm.sh}"
  if [[ ! -f "$deploy_arm_sh" ]]; then
    printf 'deploy-window-start: deploy-arm.sh not found at %s\n' "$deploy_arm_sh" >&2
    return 3
  fi
  if [[ "$deploy_arm_sh" != /* ]]; then
    local deploy_arm_dir=""
    deploy_arm_dir="$(cd "$(dirname "$deploy_arm_sh")" 2>/dev/null && pwd)" || {
      printf 'deploy-window-start: cannot resolve deploy-arm.sh path: %s\n' "$deploy_arm_sh" >&2
      return 3
    }
    deploy_arm_sh="${deploy_arm_dir}/$(basename "$deploy_arm_sh")"
  fi

  local timeout_bin=""
  if command -v timeout >/dev/null 2>&1; then
    timeout_bin="timeout"
  elif command -v gtimeout >/dev/null 2>&1; then
    timeout_bin="gtimeout"
  fi

  local -a arm_cmd=(bash "$deploy_arm_sh" find "$sha")
  if [[ -n "$timeout_bin" ]]; then
    arm_cmd=("$timeout_bin" 120 "${arm_cmd[@]}")
  fi
  local arm_rc=0 arm_out=""
  if [[ -d "$repo_root" ]]; then
    arm_out="$( (cd "$repo_root" && "${arm_cmd[@]}") 2>/dev/null )" || arm_rc=$?
  else
    arm_out="$( "${arm_cmd[@]}" 2>/dev/null )" || arm_rc=$?
  fi
  if [[ "$arm_rc" -eq 4 ]]; then
    printf 'deploy-window-start: deploy still pending for %s\n' "$sha" >&2
    return 2
  fi
  if [[ "$arm_rc" -ne 0 ]]; then
    printf 'deploy-window-start: deploy-arm.sh find failed (rc=%s) for %s\n' "$arm_rc" "$sha" >&2
    return 3
  fi

  local arm_id=""
  if [[ "$arm_out" =~ (^|[[:space:]])ARM=([0-9]+)([[:space:]]|$) ]]; then
    arm_id="${BASH_REMATCH[2]}"
  fi
  if [[ -z "$arm_id" ]]; then
    printf 'deploy-window-start: missing ARM=<id> in deploy-arm output for %s\n' "$sha" >&2
    return 3
  fi
  if [[ ! "$arm_out" =~ (^|[[:space:]])DEPLOY=success([[:space:]]|$) ]]; then
    printf 'deploy-window-start: deploy did not succeed for %s (ARM=%s)\n' "$sha" "$arm_id" >&2
    return 3
  fi

  local -a jobs_cmd=(gh api --paginate --slurp "repos/${repo_slug}/actions/runs/${arm_id}/jobs?per_page=100")
  if [[ -n "$timeout_bin" ]]; then
    jobs_cmd=("$timeout_bin" 60 "${jobs_cmd[@]}")
  fi
  local jobs_rc=0 jobs_json=""
  if [[ -d "$repo_root" ]]; then
    jobs_json="$( (cd "$repo_root" && "${jobs_cmd[@]}") 2>/dev/null )" || jobs_rc=$?
  else
    jobs_json="$( "${jobs_cmd[@]}" 2>/dev/null )" || jobs_rc=$?
  fi
  if [[ "$jobs_rc" -ne 0 || -z "$jobs_json" ]]; then
    printf 'deploy-window-start: gh api jobs query failed for run %s (rc=%s)\n' "$arm_id" "$jobs_rc" >&2
    return 3
  fi

  local job_rc=0 job_tsv=""
  job_tsv="$(printf '%s\n' "$jobs_json" | jq -r '
    if type != "array" then error("expected array") else . end
    | [.[] | .jobs[] | select(.name == "verify-peer-deploy")]
    | if length == 0 then
        ["absent", "", "", "", ""]
      else
        max_by(.id | tonumber)
        | [
            "present",
            (if (.status | type) == "string" then .status else "" end),
            (if (.conclusion | type) == "string" then .conclusion else "" end),
            (if (.completed_at | type) == "string" then .completed_at else "" end),
            (if (.completed_at | type) == "string" then
              (try (.completed_at | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 | tostring) catch "")
             else "" end)
          ]
      end
    | map("_" + .) | @tsv
  ' 2>/dev/null)" || job_rc=$?
  if [[ "$job_rc" -ne 0 || -z "$job_tsv" ]]; then
    printf 'deploy-window-start: could not parse jobs JSON for run %s\n' "$arm_id" >&2
    return 3
  fi

  local job_state="" job_status="" job_conclusion="" completed_at="" epoch=""
  IFS=$'\t' read -r job_state job_status job_conclusion completed_at epoch <<< "$job_tsv"
  job_state="${job_state#_}"
  job_status="${job_status#_}"
  job_conclusion="${job_conclusion#_}"
  completed_at="${completed_at#_}"
  epoch="${epoch#_}"

  if [[ "$job_state" == "absent" ]]; then
    local -a run_cmd=(gh api "repos/${repo_slug}/actions/runs/${arm_id}")
    if [[ -n "$timeout_bin" ]]; then
      run_cmd=("$timeout_bin" 60 "${run_cmd[@]}")
    fi
    local run_rc=0 run_json="" run_status="" run_st_rc=0
    if [[ -d "$repo_root" ]]; then
      run_json="$( (cd "$repo_root" && "${run_cmd[@]}") 2>/dev/null )" || run_rc=$?
    else
      run_json="$( "${run_cmd[@]}" 2>/dev/null )" || run_rc=$?
    fi
    if [[ "$run_rc" -ne 0 || -z "$run_json" ]]; then
      printf 'deploy-window-start: verify-peer-deploy absent and run status query failed for run %s (rc=%s)\n' "$arm_id" "$run_rc" >&2
      return 3
    fi
    run_status="$(printf '%s\n' "$run_json" | jq -r 'if (.status | type) == "string" then .status else empty end' 2>/dev/null)" || run_st_rc=$?
    if [[ "$run_st_rc" -ne 0 || -z "$run_status" ]]; then
      printf 'deploy-window-start: could not parse run status for run %s\n' "$arm_id" >&2
      return 3
    fi
    case "$run_status" in
      queued|in_progress|waiting|requested|pending)
        printf 'deploy-window-start: verify-peer-deploy not yet present (run %s status=%s)\n' "$arm_id" "$run_status" >&2
        return 2
        ;;
      completed)
        printf 'deploy-window-start: verify-peer-deploy absent on completed run %s\n' "$arm_id" >&2
        return 3
        ;;
      *)
        printf 'deploy-window-start: unrecognized run status (%s) for run %s\n' "$run_status" "$arm_id" >&2
        return 3
        ;;
    esac
  fi
  if [[ "$job_state" != "present" ]]; then
    printf 'deploy-window-start: could not parse jobs JSON for run %s\n' "$arm_id" >&2
    return 3
  fi

  case "$job_status" in
    queued|in_progress|waiting|requested|pending)
      printf 'deploy-window-start: verify-peer-deploy still running for run %s (status=%s)\n' "$arm_id" "$job_status" >&2
      return 2
      ;;
    completed)
      ;;
    *)
      printf 'deploy-window-start: unrecognized verify-peer-deploy status (%s) for run %s\n' "${job_status:-empty}" "$arm_id" >&2
      return 3
      ;;
  esac

  if [[ "$job_conclusion" != "success" ]]; then
    printf 'deploy-window-start: verify-peer-deploy did not succeed for run %s (conclusion=%s)\n' "$arm_id" "${job_conclusion:-empty}" >&2
    return 3
  fi

  if [[ ! "$epoch" =~ ^[1-9][0-9]*$ ]] || (( 10#$epoch <= 1700000000 )); then
    printf 'deploy-window-start: invalid completed_at (%s) for verify-peer-deploy on run %s\n' "${completed_at:-empty}" "$arm_id" >&2
    return 3
  fi

  printf '%s\n' "$epoch"
  return 0
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -euo pipefail
  if [[ $# -ne 1 ]]; then
    printf 'usage: %s <40-hex-commit-sha>\n' "$0" >&2
    exit 3
  fi
  rc=0
  deploy_window_start_epoch "$1" || rc=$?
  exit "$rc"
fi
