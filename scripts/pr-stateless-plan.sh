#!/usr/bin/env bash
# Compare one Terraform root between a pull request's base and head, without Terraform state (#14331, ADR-241 amendment
# 2026-12-28). Called by the `plan` job of .github/workflows/infra-validation.yml.
#
#   pr-stateless-plan.sh --root <root directory> --out <directory under $RUNNER_TEMP>
#
# Both sides are planned cold, against an empty local backend, with -refresh=false, and compared by address. The result goes
# to <out>/comment.md, which the job posts. It holds names only (addresses, attribute names, file names), because a plan
# document holds every value in clear text and the comment is public. The job runs on any branch, so it holds no state
# credential: do not add one here. A root that cannot be planned cold gets a .pr-plan-skip, never a state read.
#
# Exit 0: compared, or the base could not be planned (a ::warning:: says so). Exit 1: the head does not plan, or the
# comparison did not finish; the named verdict is in the run log. Once the arguments are accepted, every exit path leaves a
# comment.md.
#
# The caller supplies the five TF_VAR_* names in FORWARDED. Terraform sees those, a temporary HOME and nothing else.
#
# Guards: apps/web-platform/infra/pr-stateless-plan.test.sh (Guards 1 and 2).
set -uo pipefail
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 1
JQ_PROGRAM="$SCRIPT_DIR/lib/pr-stateless-plan.jq"
FIXTURE="tests/pr-plan-inert.tfvars"
OVERRIDE="zz_pr_stateless_override.tf"
# The credentials step of the plan job writes exactly these.
FORWARDED=" TF_VAR_github_plan_actions_credential TF_VAR_doppler_token_tf TF_VAR_cf_api_token_r2 TF_VAR_cf_api_token_r2_soleur TF_VAR_hcloud_token "

ROOT="" OUT="" WORK="" LOG_TOKEN="" CASE="unfinished"
BASE_ID="unknown" HEAD_ID="unknown"

printable() { printf '%s' "$1" | LC_ALL=C tr -c 'A-Za-z0-9_./-' '?'; }
refuse() { # <verdict> <text>: the text is fixed, or the caller passed its variable part through printable
  printf '::error title=pr-stateless-plan::verdict=%s %s\n' "$1" "$2"
  exit 1
}

# Canonical assert_fixture_dir - byte-identical copy (fixture-scan.py requires the verbatim body).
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

# Terraform's text goes to the run log only, and there it must not be able to issue workflow commands.
log_fence_open() {
  LOG_TOKEN="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
  [[ ${#LOG_TOKEN} -eq 32 ]] || { LOG_TOKEN=""; refuse no_random_token "could not read /dev/urandom"; }
  printf '::stop-commands::%s\n' "$LOG_TOKEN"
}
log_fence_close() {
  [[ -n "$LOG_TOKEN" ]] || return 0
  printf '\n::%s::\n' "$LOG_TOKEN"
  LOG_TOKEN=""
}

run_url() {
  [[ -n "${GITHUB_SERVER_URL:-}" && -n "${GITHUB_REPOSITORY:-}" && -n "${GITHUB_RUN_ID:-}" ]] || return 0
  printf '%s/%s/actions/runs/%s' "$GITHUB_SERVER_URL" "$GITHUB_REPOSITORY" "$GITHUB_RUN_ID"
}

# The ONE writer of comment.md. It passes a facts document to the renderer, whose first step filters every string.
write_comment() {
  local projection="$WORK/projection.json" list
  assert_fixture_dir "$WORK"
  assert_fixture_dir "$OUT"
  [[ "$CASE" == compared || "$CASE" == base_unplanned ]] || projection=/dev/null
  for list in files imports nested; do
    [[ -s "$WORK/$list.json" ]] || printf '[]' > "$WORK/$list.json"
  done
  jq -n --arg root "$ROOT" --arg case "$CASE" --arg base_id "$BASE_ID" --arg head_id "$HEAD_ID" --arg run_url "$(run_url)" \
    --slurpfile projection "$projection" --slurpfile files "$WORK/files.json" --slurpfile imports "$WORK/imports.json" \
    --slurpfile nested "$WORK/nested.json" \
    '{root: $root, case: $case, base_id: $base_id, head_id: $head_id, run_url: $run_url, projection: $projection[0],
      files: $files[0], imports: $imports[0], nested: $nested[0]}' > "$WORK/facts.json" || return 1
  jq -rn --arg mode render --slurpfile facts "$WORK/facts.json" -f "$JQ_PROGRAM" > "$WORK/comment.md" || return 1
  [[ -s "$WORK/comment.md" ]] || return 1
  # A rename, so that a link planted at the target is replaced and never followed.
  rm -f -- "$OUT/.comment.md.new" && cp -- "$WORK/comment.md" "$OUT/.comment.md.new" || return 1
  mv -fT -- "$OUT/.comment.md.new" "$OUT/comment.md" || return 1
  [[ -f "$OUT/comment.md" && ! -L "$OUT/comment.md" ]]
}

finish() {
  local rc=$?
  trap - EXIT
  log_fence_close
  if [[ -n "$WORK" && -d "$WORK" ]]; then
    if ! write_comment; then
      rm -f -- "$OUT/comment.md"
      printf '::error title=pr-stateless-plan::verdict=comment_not_written the comment could not be written\n'
      rc=1
    fi
    rm -rf -- "$WORK"
  fi
  exit "$rc"
}

# Terraform with a closed environment. Everything else is unset in the subshell. No value is passed on a command line
# (`env NAME=value` would show the token in the process list).
terraform_closed() ( # <directory> <arguments...>
  cd "$1" || exit 1
  shift
  name="" cache="${TF_PLUGIN_CACHE_DIR:-$WORK/plugin-cache}" home="$WORK/home" path="$PATH"
  while read -r _ _ name; do unset -f "$name"; done < <(declare -Fx)
  while IFS= read -r name; do
    [[ "$FORWARDED" == *" $name "* ]] || unset "$name" 2> /dev/null || export -n "${name?}"
  done < <(compgen -e)
  export PATH="$path" HOME="$home" LC_ALL=C.UTF-8 TF_IN_AUTOMATION=1 CHECKPOINT_DISABLE=1 TF_PLUGIN_CACHE_DIR="$cache"
  exec terraform "$@"
)

side_dir() { printf '%s/%s/%s' "$WORK" "$1" "$ROOT"; }
has_root() { # <side>: the side has Terraform code at the root's top level
  [[ -n "$(find "$(side_dir "$1")" -maxdepth 1 -type f \( -name '*.tf' -o -name '*.tf.json' \) -print -quit 2> /dev/null)" ]]
}

extract_side() { # <side> <commit>
  mkdir -p "$WORK/$1" || return 1
  git cat-file -e "$2:$ROOT" 2> /dev/null || return 0
  git archive --format=tar "$2" -- "$ROOT" | tar -x -C "$WORK/$1"
}

# An import block makes a live provider read even without a refresh. Remove the blocks and record their `to` addresses.
strip_imports() { # <file>; appends to $WORK/imports.txt; non-zero when a block has an unexpected shape
  awk -v found="$WORK/imports.txt" '
    !inside && /^[ \t]*import[ \t]*\{[ \t]*((#|\/\/).*)?\r?$/ { match($0, /^[ \t]*/); indent = substr($0, 1, RLENGTH); inside = 1; next }
    inside && index($0, indent "}") == 1 { inside = 0; next }
    inside && /^[ \t]*(resource|data|module|variable|locals|output|provider|terraform|import|moved|removed|check|ephemeral)[ \t"{]/ { bad = 1; exit }
    inside { if ($0 ~ /^[ \t]*to[ \t]*=/) { sub(/^[ \t]*to[ \t]*=[ \t]*/, ""); print >> found } next }
    { print }
    END { exit (bad || inside) ? 1 : 0 }' "$1" > "$1.stripped" || return 1
  mv -f -- "$1.stripped" "$1"
}

prepare_side() { # <side>: strip imports, refuse an unknown remote state, write the override
  local side="$1" dir file names
  dir="$(side_dir "$side")"
  rm -rf -- "$dir/.terraform" "$dir/terraform.tfstate" "$dir/terraform.tfstate.backup"
  if [[ -n "$(find "$dir" -maxdepth 1 -name '*.tf.json' -exec grep -lE '"(import|terraform_remote_state)"' {} +)" ]]; then
    refuse unread_tf_json "the $side has a .tf.json file with an import or a remote state, which this comparison does not read"
  fi
  for file in "$dir"/*.tf; do
    [[ -f "$file" && ! -L "$file" ]] || continue
    strip_imports "$file" || refuse import_not_stripped "an import block of the $side has an unexpected shape"
  done
  if grep -qE '^[[:space:]]*import[[:space:]]*\{[[:space:]]*((#|//).*)?$' "$dir"/*.tf 2> /dev/null; then
    refuse import_not_stripped "an import block of the $side is left"
  fi
  names="$(
    { find "$dir" -maxdepth 1 -name '*.tf' -exec cat {} +
      [[ ! -d "$dir/modules" ]] || find "$dir/modules" -name '*.tf' -exec cat {} +
    } | sed -nE 's/^[[:space:]]*data[[:space:]]+"?terraform_remote_state"?[[:space:]]+"?([A-Za-z0-9_-]+).*/\1/p' | sort -u
  )" || refuse extract_failed "the code of the $side could not be read"
  if [[ -n "$names" && "$names" != sentry ]]; then
    refuse undeclared_state_read "the $side reads a remote state other than sentry. Give the root a .pr-plan-skip, or add an inert default here"
  fi
  assert_fixture_dir "$dir"
  {
    printf 'terraform {\n  backend "local" {}\n}\n'
    if [[ "$names" == sentry ]]; then
      # The bastion wants a DSN of another project on the ingest host that the fixture names for sentry_dsn.
      printf 'data "terraform_remote_state" "sentry" {\n  backend = "local"\n  config = {\n    path = "%s"\n  }\n' "$WORK/empty.tfstate"
      printf '  defaults = {\n    bastion_identity_dsn = "https://0000placeholder0000@placeholder.invalid/2"\n  }\n}\n'
    fi
  } > "$dir/$OVERRIDE" || refuse override_not_written "could not write the override of the $side"
}

plan_side() { # <side>: 0 planned, 2 the plan failed; everything else ends the run
  local side="$1" dir fixture_side rc=0 args=()
  dir="$(side_dir "$side")"
  assert_fixture_dir "$WORK"
  prepare_side "$side"
  # Both sides get the same files in the same order: the base's fixture, then the head's.
  for fixture_side in base head; do
    if [[ -f "$(side_dir "$fixture_side")/$FIXTURE" ]]; then
      args+=("-var-file=$(side_dir "$fixture_side")/$FIXTURE")
    fi
  done
  log_fence_open
  terraform_closed "$dir" init -input=false -no-color -lockfile=readonly 2>&1 || rc=$?
  log_fence_close
  [[ $rc -eq 0 ]] || refuse init_failed "terraform init failed on the $side"
  [[ "$(jq -r '.backend.type' "$dir/.terraform/terraform.tfstate" 2> /dev/null)" == local ]] \
    || refuse backend_not_local "the backend of the $side is not local after init"
  printf 'pr-stateless-plan: side=%s backend=local\n' "$side"
  log_fence_open
  terraform_closed "$dir" plan -refresh=false -lock=false -input=false -no-color -out="$WORK/$side.tfplan" "${args[@]}" 2>&1 || rc=$?
  log_fence_close
  [[ $rc -eq 0 ]] || return 2
  log_fence_open
  terraform_closed "$dir" show -json "$WORK/$side.tfplan" > "$WORK/$side.json" || rc=$?
  log_fence_close
  [[ $rc -eq 0 ]] || refuse show_failed "terraform show failed on the $side"
  jq -e '.format_version' "$WORK/$side.json" > /dev/null || refuse show_failed "the plan document of the $side does not parse"
}

# Changed files that the comparison cannot see: files that may feed a value, and Terraform code of nested roots.
list_changed_files() {
  assert_fixture_dir "$WORK"
  git diff -z --no-renames --ignore-submodules=none --name-only 'HEAD^1' HEAD -- "$ROOT/" > "$WORK/changed" || return 1
  jq -Rs --arg prefix "$ROOT/" 'split("\u0000")[:-1] | map(ltrimstr($prefix))' "$WORK/changed" > "$WORK/changed.json" || return 1
  jq '[.[] | select(test("\\.tf(\\.json)?$") | not)
           | select(test("(^|/)(tests?|test-fixtures|__tests__)/|\\.(test|spec)\\.[^/]*$|\\.tftest\\.(hcl|json)$") | not)]' \
    "$WORK/changed.json" > "$WORK/files.json" || return 1
  jq '[.[] | select(test("\\.tf(\\.json)?$")) | select(test("/")) | select(startswith("modules/") | not) | sub("/[^/]*$"; "")] | unique' \
    "$WORK/changed.json" > "$WORK/nested.json"
}

project() { # <base document> <head document>
  assert_fixture_dir "$WORK"
  jq -n --arg mode project --slurpfile base "$1" --slurpfile head "$2" -f "$JQ_PROGRAM" > "$WORK/projection.json" \
    || refuse projection_failed "the comparison of the two plans failed"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --root) ROOT="${2:-}"; shift 2 || refuse usage "--root needs a value" ;;
    --out) OUT="${2:-}"; shift 2 || refuse usage "--out needs a value" ;;
    *) refuse usage "unknown argument" ;;
  esac
done
ROOT="${ROOT%/}"
case "/$ROOT/" in //*|*/../*|*/./*|/-*) refuse usage "--root must be a directory of this repository" ;; esac
[[ -n "${RUNNER_TEMP:-}" && -d "$RUNNER_TEMP" ]] || refuse no_runner_temp "RUNNER_TEMP is not a directory"
RUNNER_TEMP="$(cd "$RUNNER_TEMP" && pwd -P)" || exit 1
OUT="$(realpath -m -- "${OUT:-/}")" || exit 1
[[ "$OUT" == "$RUNNER_TEMP"/?* ]] || refuse out_not_private "--out must be below RUNNER_TEMP"
for tool in git tar jq terraform awk; do
  command -v "$tool" > /dev/null || refuse tool_missing "$tool is not on PATH"
done
mkdir -p -- "$OUT" || refuse out_not_private "--out could not be created"

umask 077
WORK="$(mktemp -d "$RUNNER_TEMP/pr-stateless-work.XXXXXXXX")" || refuse no_work_directory "mktemp failed"
assert_fixture_dir "$WORK"
trap finish EXIT
trap 'exit 1' INT TERM HUP
mkdir -p "$WORK/home" "$WORK/plugin-cache" || exit 1
printf '{"version":4,"terraform_version":"1.0.0","serial":1,"lineage":"pr-stateless-plan","outputs":{},"resources":[],"check_results":null}\n' > "$WORK/empty.tfstate"
: > "$WORK/imports.txt"

git rev-parse --verify -q 'HEAD^2^{commit}' > /dev/null \
  || refuse not_a_merge_ref "HEAD is not a merge commit, so it has no base to compare with. Check out the pull request's merge ref with fetch-depth 2"
BASE_ID="$(git rev-parse --short=10 'HEAD^1')" && HEAD_ID="$(git rev-parse --short=10 'HEAD^2')" || exit 1
if ! extract_side base 'HEAD^1' || ! extract_side head HEAD; then refuse extract_failed "git archive failed"; fi
list_changed_files || refuse changed_files_failed "the list of changed files could not be read"

base_exists=0 head_exists=0 base_planned=0 head_planned=0
has_root base && base_exists=1
has_root head && head_exists=1
[[ $((base_exists + head_exists)) -gt 0 ]] || refuse no_root "neither side has Terraform code in $(printable "$ROOT")"
if [[ $base_exists -eq 1 ]]; then plan_side base && base_planned=1; fi
if [[ $head_exists -eq 1 ]]; then plan_side head && head_planned=1; fi
sort -u "$WORK/imports.txt" | jq -Rs 'split("\n") | map(select(. != ""))' > "$WORK/imports.json" || exit 1

if [[ $head_exists -eq 1 && $head_planned -eq 0 ]]; then
  CASE=head_unplanned
  refuse head_unplanned "the head of $(printable "$ROOT") does not plan without state"
fi
if [[ $base_exists -eq 1 && $base_planned -eq 0 ]]; then
  if [[ $head_exists -eq 0 ]]; then
    CASE=deleted_unplanned
    printf '::warning title=pr-stateless-plan::%s is deleted and its base does not plan\n' "$(printable "$ROOT")"
    exit 0
  fi
  project /dev/null "$WORK/head.json"
  CASE=base_unplanned
  printf '::warning title=pr-stateless-plan::the base of %s does not plan, so there is no comparison\n' "$(printable "$ROOT")"
  exit 0
fi

base_document=/dev/null head_document=/dev/null
[[ $base_exists -eq 0 ]] || base_document="$WORK/base.json"
[[ $head_exists -eq 0 ]] || head_document="$WORK/head.json"
project "$base_document" "$head_document"
counts="$(jq -r '"\(.base_count) \(.head_count)"' "$WORK/projection.json")" || exit 1
if [[ $((base_exists + head_exists)) -eq 2 && "$counts" == "0 0" ]]; then
  refuse no_resources "neither side of $(printable "$ROOT") has a managed resource, so nothing was compared"
fi
CASE=compared
printf 'pr-stateless-plan: compared %s base=%s head=%s\n' "$(printable "$ROOT")" "${counts% *}" "${counts#* }"
