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
# comparison did not finish. Exit 2: a work directory failed its shape check. Exit 78: started under xtrace.
# The run log names a verdict, except after a signal or a failed shell command. From the moment the work directory exists,
# every exit path writes a comment.md, except when the writing itself fails; then an old one is removed. HEAD must be the
# pull request's merge commit (refs/pull/<n>/merge), whose first parent is the base.
#
# The caller supplies the five TF_VAR_* names in FORWARDED. Terraform sees those, a temporary HOME and a few fixed settings.
# Two more inputs come from the caller, PATH (it picks terraform, jq and git) and TF_PLUGIN_CACHE_DIR. Terraform sees both.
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
# All Terraform calls together, in seconds. Below the job's own limit, so that a stalled download still ends in a verdict
# and a comment.
TERRAFORM_BUDGET=420
# Files that a root reads from outside its own directory, one "<root> <path>" a line. They are extracted next to the root and
# listed when they change. Guard 2 compares these lines with the paths in the code.
OUTSIDE="
apps/web-platform/infra apps/keyward/host/keyward-host.sha256
apps/web-platform/infra apps/keyward/host/release-generation
"
# The credentials step of the plan job writes exactly these.
FORWARDED=" TF_VAR_github_plan_actions_credential TF_VAR_doppler_token_tf TF_VAR_cf_api_token_r2 TF_VAR_cf_api_token_r2_soleur TF_VAR_hcloud_token "

ROOT="" OUT="" WORK="" LOG_TOKEN="" CASE="unfinished" READS=()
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
# The same names, uncut, for the run log: the comment's lists are cut and point here.
log_lists() (
  log_fence_open
  jq . "$WORK/facts.json"
  log_fence_close
)

finish() {
  local rc=$?
  trap - EXIT
  log_fence_close
  if [[ -n "$WORK" && -d "$WORK" ]]; then
    if ! write_comment; then
      rm -f -- "$OUT/comment.md"
      printf '::error title=pr-stateless-plan::verdict=comment_not_written the comment could not be written\n'
      rc=1
    else
      log_lists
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
  name="" left=$((TERRAFORM_BUDGET - SECONDS)) cache="${TF_PLUGIN_CACHE_DIR:-$WORK/plugin-cache}" home="$WORK/home" path="$PATH"
  while read -r _ _ name; do unset -f "$name"; done < <(declare -Fx)
  while IFS= read -r name; do
    [[ "$FORWARDED" == *" $name "* ]] || unset "$name" 2> /dev/null || export -n "${name?}"
  done < <(compgen -e)
  export PATH="$path" HOME="$home" LC_ALL=C.UTF-8 TF_IN_AUTOMATION=1 CHECKPOINT_DISABLE=1 TF_PLUGIN_CACHE_DIR="$cache"
  exec timeout -k 10 "$((left > 1 ? left : 1))" terraform "$@"
)
in_time() { # <exit status of terraform_closed> <side>
  # 137 is also what a child killed from outside gives, so the clock decides.
  if [[ "$1" -eq 124 || ("$1" -eq 137 && $SECONDS -ge $TERRAFORM_BUDGET) ]]; then
    refuse timed_out "terraform did not finish on the $2 within $TERRAFORM_BUDGET seconds in all. Run the job again; if it repeats, see above which call was slow"
  fi
  [[ "$1" -le 124 ]] || refuse terraform_stopped "terraform did not run to its end on the $2 (exit $1). Run the job again; if it repeats, see above"
}

side_dir() { printf '%s/%s/%s' "$WORK" "$1" "$ROOT"; }
has_root() { # <side>: the side has Terraform code at the root's top level
  [[ -n "$(find "$(side_dir "$1")" -maxdepth 1 ! -type d \( -name '*.tf' -o -name '*.tf.json' \) -print -quit 2> /dev/null)" ]]
}

extract_side() { # <side> <commit>
  assert_fixture_dir "$WORK"
  mkdir -p "$WORK/$1" || return 1
  # From an index of its own and not with `git archive`, which leaves out a file that is marked export-ignore. A new or a deleted
  # path has no entry.
  rm -f -- "$WORK/index"
  GIT_INDEX_FILE="$WORK/index" git read-tree "$2" || return 1
  git ls-tree -r -z --name-only "$2" -- "$ROOT" "${READS[@]}" > "$WORK/paths" || return 1
  GIT_INDEX_FILE="$WORK/index" git checkout-index -z --stdin --prefix="$WORK/$1/" < "$WORK/paths"
}

# An import block makes a live provider read even without a refresh. Remove the blocks and record their `to` addresses.
# The reader is a line pattern, not an HCL parser: what it does not recognise as a whole import block it refuses. On the lines of
# a block it accepts only an argument (`name = value`), a line that starts with a quote (a key or an element), a closing bracket, a
# comment or an empty line; and no comment or heredoc may open or close there. Anything else can hide the real end. A whole block
# that is itself text of a heredoc or a comment, or that stands inside another block, is still taken out and listed.
# It gets the files of the root's top level only. prepare_side refuses an import block in a module, which Terraform 1.10 refuses
# too. Newer versions accept one, so whoever raises TERRAFORM_VERSION may turn that refusal into a strip (#14331).
strip_imports() { # <file>; appends to $WORK/imports.txt; 1 when a block has an unexpected shape, 2 when a file could not be written
  : > "$1.stripped" || return 2
  awk -v found="$WORK/imports.txt" '
    (inside || /^[ \t]*import[ \t]*\{/) && /\*\/|\/\*|<</ { bad = 1; exit }
    !inside && /^[ \t]*import[ \t]*\{[ \t]*((#|\/\/).*)?\r?$/ { match($0, /^[ \t]*/); indent = substr($0, 1, RLENGTH); inside = 1; to = 0; next }
    inside && index($0, indent "}") == 1 {
      if (!to || substr($0, length(indent) + 2) !~ /^[ \t]*((#|\/\/).*)?\r?$/) { bad = 1; exit }
      inside = 0; next
    }
    inside && !/^[ \t]*([A-Za-z_][A-Za-z0-9_-]*[ \t]*=|"|#|\/\/|[]})]|\r?$)/ { bad = 1; exit }
    inside { if ($0 ~ /^[ \t]*to[ \t]*=/) { to = 1; sub(/^[ \t]*to[ \t]*=[ \t]*/, ""); sub(/[ \t]+(#|\/\/).*$/, ""); print >> found } next }
    { print }
    END { if (fflush("/dev/stdout") != 0) exit 2; exit (bad || inside) ? 1 : 0 }' "$1" > "$1.stripped" || return
  mv -f -- "$1.stripped" "$1" || return 2
}

# The base is checked first and a refusal ends the run. If the `plan` job becomes a required check, "does not block the merge"
# is false, and ruling Z1 of #14331 reverses.
HEAD_UNCHECKED=" The head was not checked. This check is not required, so it does not block the merge."
# Name the file and one way out. The path is relative to the root, or to the repository for a file outside it.
name_of() { # <side> <file>
  local name="${2#"$WORK/$1/"}"
  printf '%s of the %s of %s' "$(printable "${name#"$ROOT/"}")" "$1" "$(printable "$ROOT")"
}
refuse_file() { # <side> <file> <verdict> <what the file does> <way out>
  local note=""
  if [[ "$1" == base ]]; then
    note="$HEAD_UNCHECKED If this pull request removes this from the file, merging it clears the refusal. If it does not, repair it here or in another pull request. When the repair is on main, update this branch; a re-run compares the old commits."
  fi
  refuse "$3" "$(name_of "$1" "$2") $4. Way out: $5.$note"
}
refuse_import() { # <side> <file>
  refuse_file "$1" "$2" import_not_stripped "has an import block that this comparison cannot remove" \
    "write the block in a .tf file at the root's top level, with 'import {' and '}' on lines of their own at the same indentation, a 'to' line, every other line of it 'name = value' (put a multi-line value on one line), a quoted key or element, a closing bracket, a # or // comment or empty, and none of /*, */ and <<; or remove the block if its import has already been applied; or, if it is text in a heredoc, move the text to a file and read it with file()"
}
refuse_unread() { # <side> <file>: a fault of the machine, so there is nothing to repair in the file
  local note=""
  [[ "$1" == head ]] || note="$HEAD_UNCHECKED"
  refuse extract_failed "$(name_of "$1" "$2") could not be read or rewritten. Run the job again.$note"
}
file_has() { # <side> <pattern> <file>: 0 found, 1 not found; a file that cannot be read ends the run
  local rc=0
  LC_ALL=C grep -qE -- "$2" "$3" 2> /dev/null || rc=$?
  [[ $rc -le 1 ]] || refuse_unread "$1" "$3"
  return "$rc"
}

# A link or a submodule at, above or below a path that is read is refused, because its target may be code that is not read here.
# This reads the commit and runs before has_root: a root that is a link, or that stands below one, looks like an absent root.
refuse_links() { # <side> <commit>
  local path entry
  assert_fixture_dir "$WORK"
  (
    for path in "$ROOT" "${READS[@]}"; do
      git ls-tree -r -z "$2" -- "$path" || exit 1
      while [[ "$path" == */* ]]; do
        path="${path%/*}"
        git ls-tree -z "$2" -- "$path" || exit 1
      done
    done
  ) > "$WORK/entries" || refuse extract_failed "the code of the $1 could not be listed. Run the job again"
  while IFS= read -r -d '' entry; do
    if [[ "$entry" == 120000\ * || "$entry" == 160000\ * ]]; then
      refuse_file "$1" "${entry#*$'\t'}" link_not_followed "is a link or a submodule, which this comparison does not follow" "commit the files themselves in its place"
    fi
  done < "$WORK/entries"
}

# Every .tf and .tf.json file of the root's top level and of modules/ is read on its own. The remote-state check is a closed list: it takes the allowed forms out of
# the text, and any mention that is left is refused. Only the import strip changes a file. Error output is dropped, because it can
# hold a raw file name. Unicode escapes (\uXXXX / \UXXXXXXXX) are refused in .tf and .tf.json so escaped labels cannot bypass the
# closed list. plan_side() enforces after `terraform init` and before `terraform plan` that every non-test resolved module in
# .terraform/modules/modules.json stays under modules/ and that `.tftest` entries stay inside the root outside .terraform/ (Ruling F9;
# note `init` still runs first under the closed credential-free environment). Not seen: a data source of another type that reads a
# state (local_file, http, external). The closed environment holds no state credential (#14331).
prepare_side() { # <side>: refuse what the comparison cannot read, strip imports, write the override
  local side="$1" dir folder file mark code sentry=0 depth allowed top rc
  local declared='^data "terraform_remote_state" "sentry" \{'
  assert_fixture_dir "$WORK"
  dir="$(side_dir "$side")"
  rm -rf -- "$dir/.terraform" "$dir/terraform.tfstate" "$dir/terraform.tfstate.backup" "$dir/terraform.tfstate.d"
  : > "$WORK/code"
  for folder in "$dir" "$dir/modules"; do
    [[ -d "$folder" ]] || continue
    depth=()
    [[ "$folder" != "$dir" ]] || depth=(-maxdepth 1)
    find "$folder" "${depth[@]}" -type f \( -name '*.tf' -o -name '*.tf.json' \) -print0 2> /dev/null | LC_ALL=C sort -z >> "$WORK/code" \
      || refuse extract_failed "the code of the $side could not be listed. Run the job again"
  done
  while IFS= read -r -d '' file; do
    top=1
    [[ "$file" != "$dir"/modules/* ]] || top=0
    mark="$(od -An -N3 -tx1 -- "$file" 2> /dev/null)" || refuse_unread "$side" "$file"
    if [[ "$mark" == " ef bb bf" ]]; then
      refuse_file "$side" "$file" byte_order_mark "starts with a byte order mark, which hides its first line from this comparison" "save the file without the mark"
    fi
    if file_has "$side" '\\[uU][0-9A-Fa-f]{4}' "$file"; then
      refuse_file "$side" "$file" unicode_escape "contains a Unicode escape sequence (\\u/\\U), which can hide block labels or keys from this comparison" "write literal UTF-8 or ASCII characters without \\u/\\U escapes"
    fi
    if [[ "$file" == *.tf.json ]]; then
      if file_has "$side" '"(import|terraform_remote_state)"' "$file"; then
        refuse_file "$side" "$file" unread_tf_json "holds an import or a remote state, which this comparison does not read in JSON" \
          "move the import, or the sentry state, into a .tf file at the root's top level. For any other state: give the root a .pr-plan-skip with its reason"
      fi
      continue
    fi
    # A whole-line comment goes, unless it holds */, which can end a block comment with code after it. A reference to the sentry
    # state reads nothing by itself. Its declaration is allowed at the top level only, because the override acts on the root only,
    # and not in an override file, because the last one by name wins and could replace the empty state.
    allowed=(-e '/^[[:blank:]]*(#|\/\/)/{/\*\//!d}' -e 's/data\.terraform_remote_state\.sentry([^A-Za-z0-9_-]|$)/ /g')
    if [[ $top -eq 1 && "$file" != */override.tf && "$file" != *_override.tf ]]; then
      allowed+=(-e "s/$declared//")
      if file_has "$side" "$declared" "$file"; then sentry=1; fi
    fi
    code="$(LC_ALL=C sed -E "${allowed[@]}" -- "$file" 2> /dev/null)" || refuse_unread "$side" "$file"
    if [[ "$code" == *terraform_remote_state* ]]; then
      refuse_file "$side" "$file" undeclared_state_read "names a remote state in a form that this comparison does not allow" \
        "For sentry: write 'data \"terraform_remote_state\" \"sentry\" {' exactly so, at the start of a line, at the root's top level, in a file not named override.tf or *_override.tf. For another state at the top level: add it to the allowed forms and give it an inert default, both in prepare_side of scripts/pr-stateless-plan.sh, or else give the root a .pr-plan-skip with its reason (it drops the comparison for the whole root). In a module: a .pr-plan-skip. A mention in a comment goes on a line of its own that starts with # or // and holds no */; in a string, reword it"
    fi
    if [[ $top -eq 1 ]]; then
      rc=0
      strip_imports "$file" 2> /dev/null || rc=$?
      [[ $rc -ne 1 ]] || refuse_import "$side" "$file"
      [[ $rc -eq 0 ]] || refuse_unread "$side" "$file"
    fi
    if file_has "$side" '(^|\*/)[[:space:]]*import[[:space:]]*(\{|/\*)' "$file"; then refuse_import "$side" "$file"; fi
  done < "$WORK/code"
  assert_fixture_dir "$dir"
  [[ ! -e "$dir/$OVERRIDE" ]] || refuse_file "$side" "$dir/$OVERRIDE" reserved_name "has the name of the file that this comparison writes" "rename the file"
  {
    printf 'terraform {\n  backend "local" {}\n}\n'
    if [[ $sentry -eq 1 ]]; then
      # The bastion wants a DSN of another project on the ingest host that the fixture names for sentry_dsn.
      printf 'data "terraform_remote_state" "sentry" {\n  backend = "local"\n  workspace = null\n  config = {\n    path = "%s"\n  }\n' "$WORK/empty.tfstate"
      printf '  defaults = {\n    bastion_identity_dsn = "https://0000placeholder0000@placeholder.invalid/2"\n  }\n}\n'
    fi
  } > "$dir/$OVERRIDE" || refuse override_not_written "could not write the override of the $side. Run the job again"
}

plan_side() { # <side>: 0 planned, 2 the plan failed; everything else ends the run
  local side="$1" dir fixture_side backend note="" rc=0 args=()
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
  in_time "$rc" "$side"
  [[ "$side" == head ]] || note="$HEAD_UNCHECKED If this pull request repairs that, merging it clears the refusal."
  [[ $rc -eq 0 ]] || refuse init_failed "terraform init failed on the $side; its error is above. If it is a download error, run the job again.$note"
  # An override file that sorts after the one written here could set a path, and then the plan would start from a filled state.
  backend="$(jq -r '.backend | if [.config[]?] | all(. == null) then .type else "\(.type)-with-settings" end' "$dir/.terraform/terraform.tfstate" 2> /dev/null)"
  printf 'pr-stateless-plan: side=%s backend=%s\n' "$side" "$(printable "${backend:-none}")"
  [[ "$backend" == local ]] || refuse backend_not_local "the backend of the $side is not the local one without settings after init, because another override file sets it. Way out: set the backend in a file not named override.tf, *_override.tf, override.tf.json or *_override.tf.json.$note"
  # Ruling F9 (#14331): when init installs any module (creating .terraform/modules), every resolved Dir must live
  # under modules/ (root "" at "." is exempt; .tftest entries "test.*" are exempt only when no root module is named
  # "test" AND their Dir stays inside the root outside .terraform/). Refuse a symlinked dir/file or unreadable/missing
  # modules.json whenever .terraform/modules exists.
  if [[ -e "$dir/.terraform/modules" || -L "$dir/.terraform/modules" ]]; then
    local mod_bad="" mod_jq_rc=0
    if [[ ! -d "$dir/.terraform/modules" || -L "$dir/.terraform/modules" || ! -f "$dir/.terraform/modules/modules.json" || -L "$dir/.terraform/modules/modules.json" ]]; then
      refuse module_outside_dir "the $side of $(printable "$ROOT") has a missing, symlinked, or non-regular .terraform/modules/modules.json (cause=missing_or_invalid_modules_json). Way out: ensure terraform init writes a regular .terraform/modules/modules.json, or give the root a .pr-plan-skip with its reason.$note"
    fi
    mod_bad="$(jq -sr '
      def clean: gsub("[^A-Za-z0-9_./-]"; "?");
      if (length != 1) or (.[0] | type != "object")
         or ((.[0].Modules | type) != "array") or ((.[0].Modules | length) == 0)
         or (.[0].Modules | all(type == "object" and (.Key | type == "string") and (.Dir | type == "string")) | not)
         or (.[0].Modules | any(.Key == "" and .Dir == ".") | not)
      then "cause=malformed_modules_json"
      else
        (.[0].Modules | any(.Key == "test")) as $has_test |
        [.[0].Modules[] |
          select((
            (.Key == "" and .Dir == ".")
            or (($has_test | not) and (.Key | startswith("test.")) and (.Dir | split("/") | length > 0 and .[0] != ".terraform" and all(. != "" and . != "." and . != "..")))
            or (.Key != "" and (.Dir | split("/") | .[0] == "modules" and all(. != "" and . != "." and . != "..")))
          ) | not) |
          (if $has_test and (.Key | startswith("test.")) then "test_collision:" else "" end) + (.Key | clean) + "=" + (.Dir | clean)
        ] | join(", ")
      end
    ' "$dir/.terraform/modules/modules.json" 2> /dev/null)" || mod_jq_rc=$?
    if [[ $mod_jq_rc -ne 0 || -n "$mod_bad" ]]; then
      [[ -n "$mod_bad" ]] || mod_bad="cause=malformed_modules_json"
      refuse module_outside_dir "the $side of $(printable "$ROOT") resolves a Terraform module outside modules/ ($mod_bad). Way out: move local modules under modules/ of the root (rename module \"test\" if test_collision is reported), or for remote/external modules give the root a .pr-plan-skip with its reason.$note"
    fi
  fi
  log_fence_open
  terraform_closed "$dir" plan -refresh=false -lock=false -input=false -no-color -out="$WORK/$side.tfplan" "${args[@]}" 2>&1 || rc=$?
  log_fence_close
  in_time "$rc" "$side"
  [[ $rc -eq 0 ]] || return 2
  log_fence_open
  { terraform_closed "$dir" show -json "$WORK/$side.tfplan" > "$WORK/$side.json"; } 2>&1 || rc=$?
  log_fence_close
  in_time "$rc" "$side"
  [[ $rc -eq 0 ]] || refuse show_failed "terraform show failed on the $side"
  jq -e '.format_version' "$WORK/$side.json" > /dev/null 2>&1 || refuse show_failed "the plan document of the $side does not parse"
}

# The changed files, because the comparison sees attributes of managed resources only, and the nested roots with changed code.
list_changed_files() {
  local nested='def nested: test("\\.tf(\\.json)?$") and test("/") and (startswith("modules/") | not); '
  assert_fixture_dir "$WORK"
  git diff -z --no-renames --ignore-submodules=none --name-only 'HEAD^1' HEAD -- "$ROOT/" "${READS[@]}" > "$WORK/changed" || return 1
  jq -Rs --arg prefix "$ROOT/" 'split("\u0000")[:-1] | map(ltrimstr($prefix))' "$WORK/changed" > "$WORK/changed.json" || return 1
  jq --arg fixture "$FIXTURE" "$nested"'[.[] | select(nested | not)
      | select(. == $fixture or test("\\.(tf|auto\\.tfvars)(\\.json)?$") or
          (test("(^|/)(tests?|test-fixtures|__tests__)/|\\.(test|spec)\\.[^/]*$|\\.tftest\\.(hcl|json)$") | not))]' \
    "$WORK/changed.json" > "$WORK/files.json" || return 1
  jq "$nested"'[.[] | select(nested) | sub("/[^/]*$"; "")] | unique' "$WORK/changed.json" > "$WORK/nested.json"
}

project() { # <base document> <head document>; jq's error text can quote a value, so it is dropped
  assert_fixture_dir "$WORK"
  jq -n --arg mode project --slurpfile base "$1" --slurpfile head "$2" -f "$JQ_PROGRAM" > "$WORK/projection.json" 2> /dev/null \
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
for tool in git jq terraform awk timeout; do
  command -v "$tool" > /dev/null || refuse tool_missing "$tool is not on PATH"
done
while read -r reader path; do
  [[ "$reader" != "$ROOT" ]] || READS+=("$path")
done <<< "$OUTSIDE"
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
if ! extract_side base 'HEAD^1' || ! extract_side head HEAD; then refuse extract_failed "the code of the two commits could not be written. Run the job again"; fi
list_changed_files || refuse changed_files_failed "the list of changed files could not be read. Run the job again"

refuse_links base 'HEAD^1'
refuse_links head HEAD
base_exists=0 head_exists=0 base_planned=0 head_planned=0
has_root base && base_exists=1
has_root head && head_exists=1
[[ $((base_exists + head_exists)) -gt 0 ]] || refuse no_root "neither side has Terraform code in $(printable "$ROOT")"
if [[ $base_exists -eq 1 ]]; then plan_side base && base_planned=1; fi
if [[ $head_exists -eq 1 ]]; then plan_side head && head_planned=1; fi
sort -u "$WORK/imports.txt" | jq -Rs 'split("\n") | map(select(. != ""))' > "$WORK/imports.json" || exit 1

if [[ $head_exists -eq 1 && $head_planned -eq 0 ]]; then
  CASE=head_unplanned
  refuse head_unplanned "the head of $(printable "$ROOT") does not plan without state: terraform plan failed on the head, and its error is above. A new variable without a default needs an inert line in $FIXTURE; a root that cannot plan cold needs a .pr-plan-skip with its reason"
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
