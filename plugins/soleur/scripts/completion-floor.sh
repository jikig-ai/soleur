#!/usr/bin/env bash
# plugins/soleur/scripts/completion-floor.sh
#
# Portable, deterministic completion-floor verifier (#12527).
#
# Usage: completion-floor.sh --phase <phase> [--root <path>] [--pr <N>] [--branch <b>]
#   phases: plan work review qa ship postmerge
#   --pr / --branch (#13384): name the run from a DETACHED checkout, where
#   `git branch --show-current` prints nothing. Ship's close-out runs from a
#   detached origin/main worktree, so it passes both. ship's pr-merged resolves
#   the PR as --pr > EXTRA_PR > `gh pr list --head <--branch | current branch>`;
#   detached with none of them fails pr-merged with a named reason on stderr
#   (reason=detached-head-no-pr-or-branch) instead of querying an empty --head.
#
# Emits exactly one line to stdout:
#   SOLEUR_FLOOR_GATE phase=<p> status=pass|fail missing=<comma-list>
# Exit codes: 0 pass, 1 fail (missing artifacts), 2 usage/unknown/internal error.
#
# Fail-closed: any internal error -> exit 2 with status=fail.
#
# Mirror of plugins/soleur/lib/completion-floors.ts (check ids must match).

set -u

PHASE=""
ROOT=""
OPT_PR=""
OPT_BRANCH=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --phase) PHASE="${2:-}"; shift 2 ;;
    --root) ROOT="${2:-}"; shift 2 ;;
    --pr) OPT_PR="${2:-}"; shift 2 ;;
    --branch) OPT_BRANCH="${2:-}"; shift 2 ;;
    *) echo "SOLEUR_FLOOR_GATE phase=${PHASE:-unknown} status=fail missing=usage"; exit 2 ;;
  esac
done

if [[ -n "$OPT_PR" && ! "$OPT_PR" =~ ^[0-9]+$ ]] || [[ "$OPT_BRANCH" == -* ]]; then
  echo "SOLEUR_FLOOR_GATE phase=${PHASE:-unknown} status=fail missing=usage"; exit 2
fi

case "$PHASE" in
  plan|work|review|qa|ship|postmerge) ;;
  *) echo "SOLEUR_FLOOR_GATE phase=${PHASE:-unknown} status=fail missing=unknown-phase"; exit 2 ;;
esac

if [[ -z "$ROOT" ]]; then
  ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || ROOT=""
fi
if [[ -z "$ROOT" || ! -d "$ROOT" ]]; then
  echo "SOLEUR_FLOOR_GATE phase=${PHASE} status=fail missing=root-unresolved"
  exit 2
fi

# Resolved before the cd below, which would otherwise make a relative script path point elsewhere.
FLOOR_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
NO_REMOTE_SH="${FLOOR_DIR}/../skills/ship/scripts/local-merge-no-remote.sh"

cd "$ROOT" || { echo "SOLEUR_FLOOR_GATE phase=${PHASE} status=fail missing=root-unreadable"; exit 2; }

BRANCH="$(git branch --show-current 2>/dev/null)" || BRANCH=""
[[ -n "$OPT_BRANCH" ]] && BRANCH="$OPT_BRANCH"
BASE_REF="origin/main"

# Zero git remotes (ship's no-remote path, ship/references/no-remote-local-merge.md): there is no
# origin/main, so the phases that diff against a base (plan, work, review, qa, ship) read the local
# default branch that the ship script's `detect` resolves. Undecidable -> fail closed, never a
# fallback to the nonexistent origin/main; postmerge reads no base and is not blocked by it.
NO_REMOTE=0
base_missing=""
if remotes="$(git remote 2>/dev/null)" && [[ -z "$remotes" ]]; then
  NO_REMOTE=1
  detect_line="$(bash "$NO_REMOTE_SH" detect 2>/dev/null)" || detect_line=""
  case "$detect_line" in
    "SHIP_REMOTE=none base=unresolved") base_missing="base-unresolved" ;;
    "SHIP_REMOTE=none base="?*) BASE_REF="refs/heads/${detect_line#SHIP_REMOTE=none base=}" ;;
    *) base_missing="detect-failed" ;;
  esac
  case "$PHASE" in
    plan | work | review | qa | ship)
      if [[ -n "$base_missing" ]]; then
        echo "SOLEUR_FLOOR_GATE phase=${PHASE} status=fail missing=${base_missing}"
        exit 2
      fi
      ;;
  esac
fi

missing=""

add_missing() { if [[ -z "$missing" ]]; then missing="$1"; else missing="${missing},$1"; fi; }

# --- plan phase checks ---
check_plan() {
  # plan-file: a plan markdown exists under knowledge-base/project/plans/ for this branch
  plan_file=""
  if [[ -d "knowledge-base/project/plans" ]]; then
    for f in knowledge-base/project/plans/*.md; do
      [[ -e "$f" ]] || continue
      if grep -q "branch: ${BRANCH}" "$f" 2>/dev/null; then
        plan_file="$f"; break
      fi
    done
  fi
  # fallback: any plan file modified on this branch
  if [[ -z "$plan_file" ]]; then
    changed_files="$(git diff -z --no-renames --ignore-submodules=none --name-only "${BASE_REF}...HEAD" | tr '\0' '\n')"
  plan_file="$(grep '^knowledge-base/project/plans/.*\.md$' <<< "$changed_files" | head -1)"
  fi
  if [[ -z "$plan_file" || ! -f "$plan_file" ]]; then
    add_missing "plan-file"; return
  fi
  # acceptance-criteria
  if ! grep -q '^## Acceptance Criteria' "$plan_file" 2>/dev/null; then
    add_missing "acceptance-criteria"
  fi
  # tasks-md
  if [[ ! -f "knowledge-base/project/specs/${BRANCH}/tasks.md" ]]; then
    add_missing "tasks-md"
  fi
  # no-out-of-scope-edits: only plans/specs touched
  changed_files="$(git diff -z --no-renames --ignore-submodules=none --name-only "${BASE_REF}...HEAD" | tr '\0' '\n')"
  out_of_scope="$(grep -v '^knowledge-base/project/\(plans\|specs\)/' <<< "$changed_files")"
  if [[ -n "$out_of_scope" ]]; then
    add_missing "no-out-of-scope-edits"
  fi
}

# --- work phase checks ---
check_work() {
  # commit-count >= 1
  count="$(git rev-list --count "${BASE_REF}..HEAD" 2>/dev/null)" || count=0
  if [[ "$count" -lt 1 ]]; then
    add_missing "commit-count"
  fi
  # clean-tree
  if [[ -n "$(git status --porcelain 2>/dev/null)" ]]; then
    add_missing "clean-tree"
  fi
}

# --- review phase checks ---
check_review() {
  # no-open-code-review-issues — scoped to THIS PR (completion-floors.ts:
  # "for this PR"): an open code-review issue whose body cites #<PR>. The
  # unscoped count read every open code-review issue in the repo, so it could
  # never pass. A cite is `#N` or a `/pull/N` URL, from any repository —
  # a deliberately wider cite pattern than ship Phase 5.5's
  # `(Ref|Closes|Fixes) #N`. The issue sets differ too: this reads
  # code-review-labelled issues; Phase 5.5 reads open issues titled with a
  # review-origin prefix, case-insensitive (`review:`, `Code review #`,
  # `Refactor:`, `arch:`, `compound:`, `follow-through:`), any label. Scope-outs
  # (deferred-scope-out) stay open by design and synthetic-test issues are
  # fixtures; both are excluded, as ship Phase 5.5's merge gate excludes them.
  # Fail-closed: an unresolved PR, a failed read, or a full page (the PR's
  # issue may sit past it) is "missing". stdout only — gh's stderr hint must
  # not reach a parsed value (#12697).
  pr="$(gh pr view --json number --jq .number 2>/dev/null)" || pr=""
  if [[ ! "$pr" =~ ^[0-9]+$ ]]; then
    add_missing "no-open-code-review-issues"
  else
    open_issues="$(gh issue list --label code-review --state open -L 1000 --json number,body,labels \
      --jq "if length >= 1000 then \"page-full\" else [.[]
        | select(([(.labels // [])[].name] | index(\"deferred-scope-out\") or index(\"synthetic-test\")) | not)
        | select((.body // \"\") | test(\"(#|/pull/)${pr}([^0-9]|\$)\"))] | length end" 2>/dev/null)" || open_issues=""
    if [[ ! "$open_issues" =~ ^[0-9]+$ || "$open_issues" -gt 0 ]]; then
      add_missing "no-open-code-review-issues"
    fi
  fi
  # attestation-trailers — parsed Reviewed-Coverage trailer in branch range (#13202)
  local base_sha trailers_out trailers_rc
  base_sha="$(git rev-parse --verify --quiet "${BASE_REF}^{commit}" 2>/dev/null)" || base_sha=""
  if [[ -z "$base_sha" ]]; then
    echo "completion-floor: attestation-trailers unresolvable reason=base-ref-missing base=${BASE_REF} — fetch or resolve ${BASE_REF}" >&2
    add_missing "attestation-trailers"
  else
    trailers_out="$(git log --first-parent --format='%(trailers:key=Reviewed-Coverage,valueonly)' "${base_sha}..HEAD" -- 2>/dev/null)"
    trailers_rc=$?
    if [[ "$trailers_rc" -ne 0 ]]; then
      echo "completion-floor: attestation-trailers unresolvable reason=git-log-failed rc=${trailers_rc} range=${BASE_REF}..HEAD" >&2
      add_missing "attestation-trailers"
    elif ! grep -q '[^[:space:]]' <<< "$trailers_out"; then
      echo "completion-floor: attestation-trailers missing reason=no-parsed-reviewed-coverage range=${BASE_REF}..HEAD — inspect git log --first-parent" >&2
      add_missing "attestation-trailers"
    fi
  fi
}

# --- qa phase checks ---
check_qa() {
  # test-scenarios-or-marker
  plan_file=""
  for f in knowledge-base/project/plans/*.md; do
    [[ -e "$f" ]] || continue
    if grep -q "branch: ${BRANCH}" "$f" 2>/dev/null; then plan_file="$f"; break; fi
  done
  has_scenarios=false
  has_marker=false
  if [[ -n "$plan_file" && -f "$plan_file" ]]; then
    grep -qi '## Test Scenarios' "$plan_file" 2>/dev/null && has_scenarios=true
    grep -qi 'no-test-scenarios' "$plan_file" 2>/dev/null && has_marker=true
  fi
  if [[ "$has_scenarios" != true && "$has_marker" != true ]]; then
    # docs-only exemption: if no non-doc files changed, exempt
    changed_files="$(git diff -z --no-renames --ignore-submodules=none --name-only "${BASE_REF}...HEAD" | tr '\0' '\n')"
    non_docs="$(grep -vE '\.(md|mdx|rst|txt)$' <<< "$changed_files")"
    if [[ -n "$non_docs" ]]; then
      add_missing "test-scenarios-or-marker"
    fi
  fi
}

# --- ship phase checks ---
check_ship() {
  # local-merge (zero remotes): ship finished with a local fast-forward, so the branch must be
  # contained in the local default branch, with nothing left uncommitted, and must not BE it.
  if [[ "$NO_REMOTE" -eq 1 ]]; then
    local st
    if ! st="$(git status --porcelain --untracked-files=no 2>/dev/null)"; then
      add_missing "git-error"
    elif [[ -n "$st" ]]; then
      add_missing "uncommitted-changes"
    fi
    if [[ -z "$BRANCH" || "refs/heads/$BRANCH" == "$BASE_REF" ]]; then
      add_missing "local-merge"
      return
    fi
    anc_rc=0
    git merge-base --is-ancestor HEAD "$BASE_REF" 2>/dev/null || anc_rc=$?
    case "$anc_rc" in
      0) ;;
      1) add_missing "local-merge" ;;
      *) add_missing "git-error" ;;
    esac
    return
  fi
  # pr-merged: requires a PR number; check via gh if available
  # Precedence: --pr > EXTRA_PR > the PR whose head is --branch / the branch.
  pr_num="$OPT_PR"
  if [[ -z "$pr_num" && -n "${EXTRA_PR:-}" ]]; then pr_num="$EXTRA_PR"; fi
  if [[ -z "$pr_num" ]]; then
    if [[ -z "$BRANCH" ]]; then
      # Detached HEAD and nothing names the run: `gh pr list --head ""` would
      # match nothing (or another run's PR), so say why instead (#13384).
      echo "completion-floor: pr-merged unresolvable reason=detached-head-no-pr-or-branch — pass --pr <N> or --branch <b>" >&2
      add_missing "pr-merged"; return
    fi
    pr_num="$(gh pr list --head "$BRANCH" --state all --json number --jq '.[0].number' 2>/dev/null)" || pr_num=""
  fi
  [[ "$pr_num" == "null" ]] && pr_num=""
  if [[ -z "$pr_num" ]]; then
    add_missing "pr-merged"; return
  fi
  state="$(gh pr view "$pr_num" --json state --jq '.state' 2>/dev/null)" || state=""
  if [[ "$state" != "MERGED" ]]; then
    add_missing "pr-merged"
  fi
}

# --- postmerge phase checks ---
check_postmerge() {
  # deploy-health: best-effort; default pass if no probe configured
  # Reuse observability discoverability: require a SOLEUR marker-capable probe script exists.
  if [[ ! -f "scripts/betterstack-query.sh" && ! -f "plugins/soleur/scripts/betterstack-query.sh" ]]; then
    : # no probe available; treat as pass (no false halt)
  fi
  # postmerge always passes in this minimal implementation unless explicitly failed
  :
}

case "$PHASE" in
  plan) check_plan ;;
  work) check_work ;;
  review) check_review ;;
  qa) check_qa ;;
  ship) check_ship ;;
  postmerge) check_postmerge ;;
esac

if [[ -z "$missing" ]]; then
  echo "SOLEUR_FLOOR_GATE phase=${PHASE} status=pass missing="
  exit 0
else
  echo "SOLEUR_FLOOR_GATE phase=${PHASE} status=fail missing=${missing}"
  exit 1
fi
