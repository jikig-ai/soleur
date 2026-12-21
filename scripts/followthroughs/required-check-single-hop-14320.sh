#!/usr/bin/env bash
# Follow-through probe for #14320: after the merge, each of the three collapsed required checks
# (`sentry-destroy-required`, `rundevoo-destroy-required`, `vendor-pin-required`) is its run's ONLY non-skipped job
# on `pull_request` and on `merge_group`, so the required check never waits behind an upstream job (P1; ADR-032
# Amendment 2026-12-18).
#
# Evidence bar, per (workflow, event) cell of apply-sentry-infra.yml / apply-rundevoo-infra.yml / vendor-pin-verify.yml
# x pull_request / merge_group (6 cells):
#   * the newest NEED (5) completed runs of that event created AFTER the floor. The floor is the committer time of the
#     commit that added this file, i.e. the merge (a workflow edit takes effect at merge, so there is no lag). A shallow
#     checkout is refused (its boundary commit would read as the adding one), and so is a directory that is not a
#     repository. The listing is filtered server-side (status, created) AND client-side (created after the floor, the
#     event), so a pre-merge run can never enter the sample;
#   * each sampled run's latest-attempt jobs list has no `detect-changes`, `plan_pr` or `verify-upstream-blobs` job (any
#     conclusion), no non-skipped `preflight`, and exactly one non-skipped job, the required one. That makes the
#     required job's queue start equal the run's first job's, which is P1.
# It asserts P1 only and prints no latency: its own timings are not comparable with the BEFORE table, which was taken
# with scripts/decompose-check-latency-14041.sh (the tracker carries that command for the comparable AFTER rows).
#
# Exit semantics (sweep-followthroughs.sh contract; CTO ruling D6):
#   0 PASS              all 6 cells hold >= NEED post-floor runs and every sampled run holds the property
#   1 FAIL              a sampled run breaks the property (wins over 3: the other cells are still read), or a cell is still
#                       below NEED more than DEADLINE_DAYS (14) after the floor
#   2 NOT YET           a cell below NEED, inside the deadline
#   3 CANNOT ESTABLISH  a tool or GH_TOKEN missing, a read or parse failed, a jobs page incomplete, a bad clock or floor,
#                       or the checkout is shallow or not a repository
#  78 REFUSED           xtrace is on while GH_TOKEN is set (#7797)
#
# OUTPUT. The sweeper posts the tail of stdout and stderr to a public comment, so stderr is closed straight after the
# xtrace refusal and stdout carries only counts, workflow filenames, event names, run ids and fixed slugs.
#
# CREDENTIAL POSTURE: GH_TOKEN only (the sweeper's GITHUB_TOKEN, actions: read), declared via the directive's
# `secrets=GH_TOKEN`. About 6 list calls and 30 jobs calls per sweep. Test seams RCSH_NOW_EPOCH and RCSH_PROBE_FLOOR are
# inert under the sweeper's env -i.
#
# RETIREMENT: when the #14320 follow-through tracker closes, delete this file, required-check-single-hop-14320.test.sh,
# their scripts/test-all.sh run_suite line, the AFFECTED_SCRIPTS_REQUIRED_CHECK_SINGLE_HOP_14320_PATHS array of
# scripts/lib/test-affected-paths.sh, the scripts/suite-durations.tsv / scripts/suite-shard-legs.tsv rows and the two
# .github/CODEOWNERS lines; re-census with `git grep required-check-single-hop-14320`.

set -uo pipefail

case "$-" in
  *x*)
    if [[ -n "${GH_TOKEN:+x}${GITHUB_TOKEN:+x}" ]]; then
      printf 'REFUSED: xtrace is on; this probe holds GH_TOKEN and -x would print it (#7797)\n'
      exit 78
    fi
    ;;
esac

exec 2>/dev/null

REPO='jikig-ai/soleur'
WORKFLOWS=(apply-sentry-infra.yml apply-rundevoo-infra.yml vendor-pin-verify.yml)
EVENTS=(pull_request merge_group)
EXPECTED_CELLS=6
NEED=5
DEADLINE_DAYS=14
MAX_REPORT=20
PROBE_REL='scripts/followthroughs/required-check-single-hop-14320.sh'

cannot() { # cannot <slug> [<where>]
  printf 'CANNOT ESTABLISH: %s%s\n' "$1" "${2:+ $2}"
  exit 3
}

for need in gh jq date git tail sort head; do
  command -v "$need" >/dev/null 2>&1 || cannot "$need is not installed"
done

required_job() {
  case "$1" in
    apply-sentry-infra.yml) printf 'sentry-destroy-required' ;;
    apply-rundevoo-infra.yml) printf 'rundevoo-destroy-required' ;;
    vendor-pin-verify.yml) printf 'vendor-pin-required' ;;
    *) return 1 ;;
  esac
}

[[ -n "${GH_TOKEN:-}" ]] || cannot gh-token-unset

NOW="${RCSH_NOW_EPOCH:-$(date -u +%s)}"
[[ "$NOW" =~ ^[1-9][0-9]*$ ]] || cannot clock-unreadable

# The floor: the override (suite only), else the committer time of the commit that added this file (the sweeper checks
# out with full history). System and global config are not read; the pathspec is rooted.
floor_raw="${RCSH_PROBE_FLOOR:-}"
if [[ -z "$floor_raw" ]]; then
  HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || cannot repo-root-unresolved
  REPO_ROOT="$(cd "$HERE/../.." && pwd)" || cannot repo-root-unresolved
  case "$REPO_ROOT" in /*/*) : ;; *) cannot repo-root-unresolved ;; esac
  shallow="$(GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git -C "$REPO_ROOT" rev-parse --is-shallow-repository)" \
    || shallow=""
  case "$shallow" in
    false) : ;;
    true) cannot history-shallow ;;
    *) cannot not-a-repository ;;
  esac
  floor_raw="$(GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git -C "$REPO_ROOT" log --no-renames --diff-filter=A \
    --format=%cI -- ":(top)$PROBE_REL" | tail -n 1)" || floor_raw=""
fi
[[ "$floor_raw" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(Z|[+-][0-9]{2}:[0-9]{2})$ ]] || cannot floor-unknown
FLOOR="$(date -u -d "$floor_raw" +%Y-%m-%dT%H:%M:%SZ)" || FLOOR=""
[[ "$FLOOR" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || cannot floor-unknown
FLOOR_EPOCH="$(date -u -d "$FLOOR" +%s)" || cannot floor-unknown

api() { gh api "$1"; }

cannot_slug=""
cannot_where=""
cannot_record() { [[ -n "$cannot_slug" ]] || { cannot_slug="$1"; cannot_where="$2"; }; }

violations=()
cells_met=0
cells_short=0
cell_lines=()

for wf in "${WORKFLOWS[@]}"; do
  req="$(required_job "$wf")" || cannot "required-job-unknown" "$wf"
  for ev in "${EVENTS[@]}"; do
    listing="$(api "repos/$REPO/actions/workflows/$wf/runs?event=$ev&status=completed&per_page=100&created=%3E$FLOOR")" \
      || { cannot_record run-list-failed "$wf $ev"; cell_lines+=("cell $wf $ev sampled=unread"); cells_short=$((cells_short + 1)); continue; }
    # newest first; the listing is newest-first already, the sort makes it independent of that
    ids="$(jq -r --arg floor "$FLOOR" --arg ev "$ev" --argjson need "$NEED" '
        if (.workflow_runs | type) != "array" then error("shape") else . end
        | [.workflow_runs[] | select((.id | type) == "number" and (.created_at | type) == "string")
           | select(.created_at > $floor and .event == $ev)]
        | sort_by(.created_at) | reverse | .[0:$need] | .[].id' <<<"$listing")" \
      || { cannot_record run-list-unreadable "$wf $ev"; cell_lines+=("cell $wf $ev sampled=unread"); cells_short=$((cells_short + 1)); continue; }
    sampled=0
    while IFS= read -r id; do
      [[ -n "$id" ]] || continue
      [[ "$id" =~ ^[0-9]+$ ]] || { cannot_record run-list-unreadable "$wf $ev"; continue; }
      sampled=$((sampled + 1))
      jobs_json="$(api "repos/$REPO/actions/runs/$id/jobs?per_page=100&filter=latest")" \
        || { cannot_record jobs-read-failed "run=$id"; continue; }
      verdict="$(jq -r --arg req "$req" '
          if (.jobs | type) != "array" or (.total_count | type) != "number" then "unreadable"
          elif .total_count > (.jobs | length) then "incomplete"
          else
            [.jobs[] | select(.name == "detect-changes" or .name == "plan_pr" or .name == "verify-upstream-blobs")] as $old
            | [.jobs[] | select(.name == "preflight" and .conclusion != "skipped")] as $pf
            | [.jobs[] | select(.conclusion != "skipped")] as $live
            | if ($old | length) > 0 then "retired-job"
              elif ($pf | length) > 0 then "preflight-ran"
              elif ($live | length) != 1 or $live[0].name != $req then "not-single-hop"
              else "ok" end
          end' <<<"$jobs_json")" || verdict="unreadable"
      case "$verdict" in
        ok) : ;;
        retired-job | preflight-ran | not-single-hop) violations+=("$wf $ev run=$id $verdict") ;;
        incomplete) cannot_record jobs-page-incomplete "run=$id"; continue ;;
        *) cannot_record jobs-read-failed "run=$id"; continue ;;
      esac
    done <<<"$ids"
    cell_lines+=("cell $wf $ev sampled=$sampled")
    if (( sampled >= NEED )); then cells_met=$((cells_met + 1)); else cells_short=$((cells_short + 1)); fi
  done
done

(( ${#cell_lines[@]} == 0 )) || printf '%s\n' "${cell_lines[@]}"

if (( ${#violations[@]} > 0 )); then
  printf 'FAIL: %s sampled run(s) break the single-hop property (a retired job, a non-skipped preflight, or a job beside the required one):\n' "${#violations[@]}"
  printf '%s\n' "${violations[@]:0:$MAX_REPORT}"
  if (( ${#violations[@]} > MAX_REPORT )); then printf 'and %s more\n' "$(( ${#violations[@]} - MAX_REPORT ))"; fi
  exit 1
fi
if [[ -n "$cannot_slug" ]]; then
  cannot "$cannot_slug" "$cannot_where"
fi
if (( cells_met >= EXPECTED_CELLS )); then
  printf 'PASS: %s of %s cells hold >= %s completed runs since %s, and every sampled run'"'"'s only non-skipped job is the required one\n' \
    "$cells_met" "$EXPECTED_CELLS" "$NEED" "$FLOOR"
  exit 0
fi
age_days=$(( (NOW - FLOOR_EPOCH) / 86400 ))
if (( NOW - FLOOR_EPOCH > DEADLINE_DAYS * 86400 )); then
  printf 'FAIL: deadline: %s cell(s) still below %s runs %s days after the floor %s (DEADLINE_DAYS=%s); the collapsed workflows are not firing as expected\n' \
    "$(( EXPECTED_CELLS - cells_met ))" "$NEED" "$age_days" "$FLOOR" "$DEADLINE_DAYS"
  exit 1
fi
printf 'NOT YET: %s of %s cells hold >= %s runs since %s (day %s of %s)\n' "$cells_met" "$EXPECTED_CELLS" "$NEED" "$FLOOR" "$age_days" "$DEADLINE_DAYS"
exit 2
