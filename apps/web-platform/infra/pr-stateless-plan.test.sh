#!/usr/bin/env bash
# Guards 1 and 2 of #14331 PR A: scripts/pr-stateless-plan.sh and scripts/lib/pr-stateless-plan.jq, the state-free comparison
# that the `plan` job of infra-validation.yml posts on a pull request.
#
# GUARD 1, no value reaches the comment. comment.md holds only addresses, attribute names, file and directory names, commit
#   ids, counts and fixed text, on every exit path. One chokepoint: the renderer filters every string of its input in one walk.
# GUARD 2, the comparison is honest and reads no state. A green comment means that both sides were planned from their own
#   code, against an empty local backend, with the same inputs and a closed environment.
#
# TWO MODES. Without an argument the whole suite runs (infra-validation.yml, job deploy-script-tests, which has Terraform).
# `--projection-only` runs the rows that need jq and the workflow file only; scripts/test-all.sh runs it, so that part of
# Guard 1 sits in the required `test` check. In the full mode a missing Terraform is a failure when CI=true, never a skip.
#
# HOW A LEAK IS SEEN. The planted secret uses only characters that the filter keeps and sorts before every address, so
# neither the filter nor a cut-off list can hide it. Each leak row first proves the secret IS in the plan document.
#
# MUTATION ROWS. A mutant is a copy of the script pair with one exact edit, which must land. The same check that passes on
# the shipped files must fail on the copy.
#
# THREAT MODEL. Accidental drift, not evasion: who can push a branch can edit the workflow. Accepted: a literal string used
# as a for_each key shows inside an address.
set -uo pipefail

export TMPDIR="${TMPDIR:-/var/tmp}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_TOP="$(cd "$SCRIPT_DIR/../../.." && pwd)"
# shellcheck source=../../../plugins/soleur/test/lib/git-fixture-env.sh
source "$REPO_TOP/plugins/soleur/test/lib/git-fixture-env.sh" || { printf '[FATAL] the fixture-env helper did not load\n' >&2; exit 2; }
SH_REL='scripts/pr-stateless-plan.sh'
JQ_REL='scripts/lib/pr-stateless-plan.jq'
WF="$REPO_TOP/.github/workflows/infra-validation.yml"
SENTENCE='**Not compared with live state. Replace and destroy are judged by the apply on main.**'

MODE=full
case "${1-}" in
  "") ;;
  --projection-only) MODE=projection ;;
  *) printf '[FATAL] unknown argument %s\n' "$1" >&2; exit 2 ;;
esac
FULL_RAN=0
[[ "$MODE" != full ]] || FULL_RAN=1

cases=0
passes=0
fails=0
pass() { passes=$((passes + 1)); printf '  PASS: %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL: %s\n' "$1" >&2; }
pass "instrument self-test (pass)"
fail "instrument self-test (fail) - EXPECTED, subtracted below"
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then
  printf '[FATAL] INSTRUMENT BROKEN: self-test left passes=%d fails=%d, expected 1/1.\n' "$passes" "$fails" >&2
  exit 2
fi
passes=0
fails=0

eq() { # <name> <actual> <expected>
  cases=$((cases + 1))
  if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1 (got [$2], want [$3])"; fi
}
has() { # <name> <file> <fixed text, may span lines>
  cases=$((cases + 1))
  if [[ -n "$3" && -s "$2" && "$(cat -- "$2")" == *"$3"* ]]; then pass "$1"; else fail "$1 (no [$3] in $(cat -- "$2" 2> /dev/null | head -c 600))"; fi
}
hasnt() { # <name> <file> <fixed text>: an empty text or an absent or empty file is a failure, not an absence
  cases=$((cases + 1))
  if [[ -z "$3" ]]; then fail "$1 (the text to look for is empty)"
  elif [[ ! -s "$2" ]]; then fail "$1 (the file is missing or empty)"
  elif [[ "$(cat -- "$2")" == *"$3"* ]]; then fail "$1 ([$3] is present)"
  else pass "$1"; fi
}
ST_P="$passes"; ST_F="$fails"; ST_C="$cases"
{
  eq "selftest eq (must fail)" a b
  has "selftest has (must fail: empty needle)" "$SCRIPT_DIR/pr-stateless-plan.test.sh" ""
  hasnt "selftest hasnt (must fail: empty needle)" "$SCRIPT_DIR/pr-stateless-plan.test.sh" ""
  hasnt "selftest hasnt (must fail: no file)" "$SCRIPT_DIR/no-such-file" "x"
  hasnt "selftest hasnt (must fail: present)" "$SCRIPT_DIR/pr-stateless-plan.test.sh" "Guards 1 and 2"
  eq "selftest eq (must pass)" a a
} > /dev/null 2>&1
if [[ "$fails" -ne $((ST_F + 5)) || "$passes" -ne $((ST_P + 1)) || "$cases" -ne $((ST_C + 6)) ]]; then
  printf '[FATAL] INSTRUMENT BROKEN: eq/has/hasnt left passes=%d fails=%d cases=%d, expected +1/+5/+6.\n' "$passes" "$fails" "$cases" >&2
  exit 2
fi
passes="$ST_P"; fails="$ST_F"; cases="$ST_C"

for tool in jq python3 git; do command -v "$tool" > /dev/null 2>&1 || { printf '[FATAL] %s is required\n' "$tool" >&2; exit 2; }; done
python3 -c 'import yaml' > /dev/null 2>&1 || { printf '[FATAL] PyYAML is required\n' >&2; exit 2; }
for f in "$REPO_TOP/$SH_REL" "$REPO_TOP/$JQ_REL" "$WF"; do
  [[ -f "$f" ]] || { printf 'pr-stateless-plan: FAIL (input %s is missing)\n' "$f" >&2; exit 1; }
done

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

WORK="$(mktemp -d "${TMPDIR}/pr-stateless-plan.XXXXXXXX")" || { echo "FATAL: mktemp failed" >&2; exit 2; }
assert_fixture_dir "$WORK"
cleanup() { [[ -n "${WORK:-}" && -d "$WORK" ]] && rm -rf -- "$WORK"; return 0; }
trap cleanup EXIT

# Synthesized, not a credential.
PLANTED='0000-planted_Value-0000'
eq "the planted secret uses only characters that the filter keeps" "$(printf '%s' "$PLANTED" | tr -d 'A-Za-z0-9_-')" ""
eq "the planted secret sorts before every address" "$(printf '%s\n' "$PLANTED" data.x module.a terraform_data.a | LC_ALL=C sort | head -n 1)" "$PLANTED"

# mutant <name> <file: sh|jq> <old> <new>: a copy of the pair with one exact edit; prints its directory
mutant() {
  local dir="$WORK/mutant-$1"
  assert_fixture_dir "$dir"
  mkdir -p "$dir/scripts/lib"
  cp "$REPO_TOP/$SH_REL" "$dir/$SH_REL"
  cp "$REPO_TOP/$JQ_REL" "$dir/$JQ_REL"
  local target="$dir/$SH_REL"
  [[ "$2" == sh ]] || target="$dir/$JQ_REL"
  python3 - "$target" "$3" "$4" <<'PY' || { printf 'did-not-land'; return 0; }
import sys
path, old, new = sys.argv[1:4]
text = open(path, encoding="utf-8").read()
if text.count(old) != 1 or old == new:
    sys.exit(1)
open(path, "w", encoding="utf-8").write(text.replace(old, new))
PY
  printf '%s' "$dir"
}
landed() { # <name> <directory>
  cases=$((cases + 1))
  if [[ -d "$2" ]]; then pass "$1 landed"; else fail "$1 did not land: its anchor is not in the file exactly once"; fi
}

# ---------------------------------------------------------------------------------------------------------------------
echo "=== Guard 1: the projection (jq only) ==="
# ---------------------------------------------------------------------------------------------------------------------

# Two synthetic plan documents. The secret sits in a value, a map key, a nested block, a sensitive attribute, a data source
# (as an attribute name), a variable, an output and a prior state.
NESTED='module.outer.module.inner["a.b[0]"].terraform_data.deep["k"]'
document() { # <side: b|h>
  jq -n --arg s "$PLANTED" --arg side "$1" --arg nested "$NESTED" '
    def one($address; $after; $unknown): {address: $address, mode: "managed", change: {actions: ["create"], before: null, after: $after, after_unknown: $unknown}};
    { format_version: "1.2",
      variables: {token: {value: $s}},
      planned_values: {outputs: {leak: {value: $s, sensitive: true}}, root_module: {resources: [{address: "t.value", values: {input: $s}}]}},
      output_changes: {leak: {after: $s}},
      prior_state: {values: {outputs: {($s): {value: $s}}}},
      resource_changes: ([
        one("t.value"; {input: ($s + $side), same: $s}; {id: true}),
        one("t.mapkey"; {labels: {($s): $side}}; {id: true}),
        one("t.block"; {rule: [{($s): $side}]}; {rule: [{id: true}]}),
        one("t.same[0]"; {input: $s}; {id: true, user_data: true, tags: [false, true], plain: false}),
        one("t.known"; (if $side == "b" then {input: $s} else {} end); (if $side == "b" then {} else {input: true} end)),
        one($nested; {input: $side}; {}),
        {address: "data.t.read", mode: "data", change: {after: {($s): $side}, after_unknown: {}}}
      ] + (if $side == "b" then [one("t.gone"; {input: $s}; {})] else [one("t.new[\"x\"]"; {input: $s}; {}), one("module.outer.t.new"; {}; {})] end)),
      configuration: {
        provider_config: {p: {expressions: {token: {constant_value: $s}}}},
        root_module: {
          resources: [
            {mode: "managed", type: "t", name: "same", expressions: {input: {constant_value: $s}, user_data: {references: ["x"]}, tags: {}, plain: {}}},
            {mode: "data", type: "t", name: "read", expressions: {($s): {}}}],
          module_calls: {outer: {expressions: {($s): {}}, module: {resources: [], module_calls: {inner: {module: {
            resources: [{mode: "managed", type: "terraform_data", name: "deep", expressions: {input: {}}}]}}}}}}
        }}}'
}
document b > "$WORK/doc.b.json"
document h > "$WORK/doc.h.json"
eq "the synthetic documents hold the planted secret" "$(($(grep -c -F "$PLANTED" "$WORK/doc.b.json") > 5 && $(grep -c -F "$PLANTED" "$WORK/doc.h.json") > 5))" "1"

projection() { # <pair directory> <out file>
  jq -n --arg mode project --slurpfile base "$WORK/doc.b.json" --slurpfile head "$WORK/doc.h.json" -f "$1/$JQ_REL" > "$2" 2> /dev/null
}
EXPECTED="$(jq -cn --arg nested "$NESTED" '{
  base_count: 7, head_count: 8,
  added: ["module.outer.t.new", "t.new[\"x\"]"],
  removed: ["t.gone"],
  changed: [{address: $nested, attributes: ["input"]}, {address: "t.block", attributes: ["rule"]}, {address: "t.known", attributes: ["input"]},
            {address: "t.mapkey", attributes: ["labels"]}, {address: "t.value", attributes: ["input"]}],
  unknown: [{address: "t.same[0]", attributes: ["tags", "user_data"]}]}')"
projection "$REPO_TOP" "$WORK/projection.json"
eq "the projection returns exactly the expected names (a nested module address with quoted keys included)" "$(jq -c . "$WORK/projection.json")" "$EXPECTED"
hasnt "the projection holds no planted secret" "$WORK/projection.json" "$PLANTED"
jq -n --arg mode project --slurpfile base /dev/null --slurpfile head "$WORK/doc.h.json" -f "$REPO_TOP/$JQ_REL" > "$WORK/new.json"
eq "a side without a plan counts as empty" "$(jq -c '[.base_count, .head_count, (.added | length), (.removed | length), (.changed | length)]' "$WORK/new.json")" "[0,8,8,0,0]"

projection_mutant() { # <row name> <old> <new>: the secret must now be found
  local dir; dir="$(mutant "$1" jq "$2" "$3")"
  landed "$1" "$dir"
  projection "$dir" "$WORK/$1.json"
  has "$1 RED: the planted secret reaches the projection" "$WORK/$1.json" "$PLANTED"
}
projection_mutant "G1.1-values" '{address: $a, attributes: changed_names($b[$a]; $h[$a])}] as $compared' \
  '{address: $a, attributes: changed_names($b[$a]; $h[$a]), after: $h[$a].after}] as $compared'
projection_mutant "G1.2-map-keys" '    | $name ];

# Names the code sets' '    | ($name, ($h.after[$name] | objects | keys[])) ];

# Names the code sets'
projection_mutant "G1.4-data-sources" '(.resource_changes // [])[] | select(.mode == "managed")) as $r' \
  '(.resource_changes // [])[]) as $r'

# ---------------------------------------------------------------------------------------------------------------------
echo "=== Guard 1: the comment writer (jq only) ==="
# ---------------------------------------------------------------------------------------------------------------------

HOSTILE=$'x`y\nz ${{ secrets.A }} @someone <b>'
CLEAN='x?y?z ??? secrets.A ?? ?someone ?b?'
jq -n --arg h "$HOSTILE" '{root: ("infra/" + $h), case: "compared", base_id: "aaaaaaaaaa", head_id: "bbbbbbbbbb", run_url: ("https://example.invalid/" + $h),
  projection: {base_count: 3, head_count: 4, added: [("added." + $h)], removed: [("removed." + $h)],
    changed: [{address: ("changed." + $h), attributes: [("attribute." + $h)]}], unknown: [{address: ("unknown." + $h), attributes: ["user_data"]}]},
  files: [("file." + $h)], imports: [("import." + $h)], nested: [("nested." + $h)]}' > "$WORK/facts.json"
render() { # <pair directory> <facts file> <out file>
  jq -rn --arg mode render --slurpfile facts "$2" -f "$1/$JQ_REL" > "$3" 2> /dev/null
}
raw_hits() { # <file>: lines that hold one of the characters that only a filtered value may lose, outside the fixed text
  grep -cE '\$\{\{|@|secrets\.A \}|<b>|x`y' "$1" || true
}
render "$REPO_TOP" "$WORK/facts.json" "$WORK/comment.md"
eq "hostile text never reaches the comment unfiltered" "$(raw_hits "$WORK/comment.md")" "0"
for kind in infra/ added. removed. changed. attribute. unknown. file. import. nested.; do
  has "the comment shows the filtered '$kind' entry on one line" "$WORK/comment.md" "$kind$CLEAN"
done
has "the comment carries the ruled sentence" "$WORK/comment.md" "$SENTENCE"
has "the comment states exact counts" "$WORK/comment.md" "base aaaaaaaaaa: 3 resources, head bbbbbbbbbb: 4 resources"
eq "every code fence is closed" "$(($(grep -c '^```' "$WORK/comment.md") % 2))" "0"

# Each list alone is filtered, not only the first one.
for kind in added removed files imports; do
  case "$kind" in added|removed) path=".projection.$kind" ;; *) path=".$kind" ;; esac
  dir="$(mutant "G1.5-$kind" jq '($ARGS.named.facts[0] | walk(if type == "string" then safe else . end) | body)' \
    "(\$ARGS.named.facts[0] | $path as \$raw | walk(if type == \"string\" then safe else . end) | $path = \$raw | body)")"
  landed "G1.5-7 $kind" "$dir"
  render "$dir" "$WORK/facts.json" "$WORK/raw.md"
  eq "G1.5-7 RED: '$kind' skips the filter and the raw text is seen" "$(($(raw_hits "$WORK/raw.md") > 0))" "1"
done

# Caps: a long list is cut and says so; the counts stay exact; GitHub's limit is 65,536 characters.
jq '.projection.added = [range(5000) | "t.added[\(.)]"] | .projection.removed = [range(5000) | "t.removed[\(.)]"]
  | .projection.changed = [range(5000) | {address: "t.changed[\(.)]", attributes: ["input", "output"]}]
  | .projection.unknown = [range(5000) | {address: "t.unknown[\(.)]", attributes: ["user_data"]}]
  | .files = [range(5000) | "file-\(.)"] | .imports = [range(5000) | "t.import[\(.)]"] | .nested = [range(5000) | "nested-\(.)"]
  | .projection.head_count = 12345' "$WORK/facts.json" > "$WORK/long.json"
render "$REPO_TOP" "$WORK/long.json" "$WORK/long.md"
eq "a very long comparison stays below GitHub's comment limit" "$(($(wc -c < "$WORK/long.md") < 65000 && $(wc -c < "$WORK/long.md") > 20000))" "1"
has "a cut list keeps the exact count in its title" "$WORK/long.md" "**Added (5000)**"
has "a cut list says how many entries it left out" "$WORK/long.md" "more not listed. See the run log."
listed_added="$(grep -c '^t\.added\[' "$WORK/long.md")"
has "the listed and the left-out entries add up" "$WORK/long.md" "$((5000 - listed_added)) more not listed. See the run log."

headline() { # <jq edit of the facts> -> the headline line
  jq "$1" "$WORK/facts.json" > "$WORK/h.json"
  render "$REPO_TOP" "$WORK/h.json" "$WORK/h.md"
  sed -n 5p "$WORK/h.md"
}
EMPTY='.projection.added = [] | .projection.removed = [] | .projection.changed = []'
eq "headline: a difference" "$(headline .)" "Added 1, removed 1, changed 1."
eq "headline: no difference and no other file" "$(headline "$EMPTY | .files = []")" "No address was added or removed, and no comparable attribute changed."
eq "headline: no difference, but a file that may change a host" "$(headline "$EMPTY")" \
  "No address was added or removed, and no comparable attribute changed. The files below may still change a host."
eq "headline: the base does not plan" "$(headline '.case = "base_unplanned"')" "Comparison not available: the base does not plan. The head's addresses are listed below."
eq "headline: a deleted root whose base does not plan" "$(headline '.case = "deleted_unplanned"')" "Root deleted; its base does not plan."
eq "headline: the head does not plan" "$(headline '.case = "head_unplanned"')" "The head does not plan without state. See the run log."
eq "headline: an unknown case is 'did not finish'" "$(headline '.case = "something new"')" "The comparison did not finish. See the run log."

# ---------------------------------------------------------------------------------------------------------------------
echo "=== Guard 1: the workflow posts that file and nothing else ==="
# ---------------------------------------------------------------------------------------------------------------------

public_outputs() { # <workflow> -> violations: any way out of the plan job other than the one sticky comment with path:
  python3 - "$1" <<'PY'
import sys, yaml
try:
    job = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))["jobs"]["plan"]
    steps = job["steps"]
except Exception as exc:  # noqa: BLE001 - a shape failure is the violation
    print("parse %s" % type(exc).__name__)
    sys.exit(0)
allowed = {"actions/checkout", "hashicorp/setup-terraform", "DopplerHQ/cli-action", "marocchino/sticky-pull-request-comment"}
sticky = []
for i, step in enumerate(steps):
    uses = str(step.get("uses", "")).split("@")[0]
    if uses and uses not in allowed:
        print("uses %s" % uses)
    if uses == "marocchino/sticky-pull-request-comment":
        sticky.append(step)
    run = str(step.get("run", ""))
    for word in ("GITHUB_STEP_SUMMARY", "gh pr ", "gh api", "gh issue", "api.github.com"):
        if word in run:
            print("run %d holds %s" % (i, word))
if len(sticky) != 1:
    print("sticky %d" % len(sticky))
else:
    if sorted(sticky[0].get("with", {})) != ["header", "path"]:
        print("sticky inputs %s" % sorted(sticky[0].get("with", {})))
    if sticky[0].get("with", {}).get("path") != "${{ runner.temp }}/pr-stateless-plan/comment.md":
        print("sticky path")
PY
}
eq "the plan job has one public output, the comment file" "$(public_outputs "$WF")" ""
workflow_mutant() { # <name> <old> <new>
  python3 - "$WF" "$WORK/$1.yml" "$2" "$3" <<'PY'
import sys
src, out, old, new = sys.argv[1:5]
text = open(src, encoding="utf-8").read()
open(out, "w", encoding="utf-8").write(text.replace(old, new, 1) if old in text else "")
PY
  cases=$((cases + 1))
  if [[ -s "$WORK/$1.yml" ]]; then pass "$1 landed"; else fail "$1 did not land"; fi
  cases=$((cases + 1))
  if [[ -n "$(public_outputs "$WORK/$1.yml")" ]]; then pass "$1 RED: $(public_outputs "$WORK/$1.yml" | head -n 1)"; else fail "$1 stayed green"; fi
}
STICKY_PATH='          path: ${{ runner.temp }}/pr-stateless-plan/comment.md'
workflow_mutant "G1.8-message" "$STICKY_PATH" "$STICKY_PATH"$'\n          message: x'
workflow_mutant "G1.8-summary" "$STICKY_PATH" "$STICKY_PATH"$'\n      - run: cat x >> "$GITHUB_STEP_SUMMARY"'
workflow_mutant "G1.8-artifact" "$STICKY_PATH" "$STICKY_PATH"$'\n      - uses: actions/upload-artifact@0000000000000000000000000000000000000000'

# ---------------------------------------------------------------------------------------------------------------------
# Full mode: the real script on scratch repositories with a real merge commit
# ---------------------------------------------------------------------------------------------------------------------
if [[ "$MODE" == full ]]; then
  echo "=== the real script ==="
  REAL_TF="$(command -v terraform || true)"
  if [[ -z "$REAL_TF" ]]; then
    if [[ "${CI:-}" == true ]]; then
      printf 'pr-stateless-plan: FAIL (terraform is missing in CI; the comparison rows did not run)\n' >&2
      exit 1
    fi
    printf 'pr-stateless-plan: SKIP (terraform is not installed; only the --projection-only rows ran)\n' >&2
    exit 1
  fi

  ROOT='infra/demo'
  # commit_side <repository> <files directory> <message>: make the tree equal to the files directory
  commit_side() (
    git_fixture_env "$1" || exit 2
    cd "$1" || exit 2
    git rm -rqf --ignore-unmatch . > /dev/null 2>&1
    cp -a "$2/." . || exit 2
    git add -A . && git commit -q --allow-empty -m "$3"
  )
  # new_case <name>: $CASE_DIR/base and /head hold the root of each side
  new_case() {
    CASE_DIR="$WORK/case-$1"
    assert_fixture_dir "$CASE_DIR"
    mkdir -p "$CASE_DIR/base/$ROOT" "$CASE_DIR/head/$ROOT" "$CASE_DIR/repo"
    printf 'keep\n' > "$CASE_DIR/base/README"
    printf 'keep\n' > "$CASE_DIR/head/README"
  }
  build_case() { # commits base and head and leaves HEAD on the merge commit
    assert_fixture_dir "$CASE_DIR"
    (
      git_fixture_env "$CASE_DIR/repo" || exit 2
      cd "$CASE_DIR/repo" || exit 2
      git init -q -b main . && git config user.name fixture && git config user.email fixture@example.invalid && git config commit.gpgsign false
    ) || { printf '[FATAL] fixture repository\n' >&2; exit 2; }
    commit_side "$CASE_DIR/repo" "$CASE_DIR/base" base || { printf '[FATAL] fixture base\n' >&2; exit 2; }
    (git_fixture_env "$CASE_DIR/repo" && cd "$CASE_DIR/repo" && git checkout -q -b change) || exit 2
    commit_side "$CASE_DIR/repo" "$CASE_DIR/head" head || { printf '[FATAL] fixture head\n' >&2; exit 2; }
    (git_fixture_env "$CASE_DIR/repo" && cd "$CASE_DIR/repo" && git checkout -q main && git commit -q --allow-empty -m other \
      && git merge -q --no-ff -m merge change) || { printf '[FATAL] fixture merge\n' >&2; exit 2; }
  }

  S3_BACKEND='terraform {
  backend "s3" {
    bucket = "fixture-no-such-bucket"
    key    = "fixture.tfstate"
    region = "auto"
  }
}'

  # --- main: every feature in one comparison ---
  new_case main
  for side in base head; do
    d="$CASE_DIR/$side/$ROOT"
    mkdir -p "$d/tests" "$d/modules/box"
    printf '%s\n' "$S3_BACKEND" > "$d/main.tf"
    cat > "$d/state.tf" <<'EOF'
data "terraform_remote_state" "sentry" {
  count   = 1
  backend = "s3"
  config = {
    bucket = "fixture-no-such-bucket"
    key    = "other.tfstate"
    region = "auto"
  }
}
resource "terraform_data" "reads_state" {
  input = data.terraform_remote_state.sentry[0].outputs.bastion_identity_dsn
}
resource "terraform_data" "imported" {}
import {
  to = terraform_data.imported
  id = "one"
}
resource "terraform_data" "imported_too" {
  for_each = toset(["a"])
}
import {
  for_each = {
    a = "two"
  }
  to = terraform_data.imported_too["a"]
  id = each.value
}
resource "terraform_data" "after_imports" {
  input = terraform_data.imported.id
}
EOF
    printf 'resource "terraform_data" "deep" {\n  for_each = toset(["a.b"])\n  input    = "same"\n}\n' > "$d/modules/box/main.tf"
    printf 'module "box" {\n  source   = "./modules/box"\n  for_each = toset(["k"])\n}\n' > "$d/box.tf"
    printf 'variable "from_base" {\n  type = string\n}\nresource "terraform_data" "from_base" {\n  input = var.from_base\n}\n' > "$d/vars.tf"
    printf 'from_base = "placeholder"\n' > "$d/tests/pr-plan-inert.tfvars"
  done
  b="$CASE_DIR/base/$ROOT" h="$CASE_DIR/head/$ROOT"
  printf 'variable "from_head" {\n  type = string\n}\nresource "terraform_data" "from_head" {\n  input = var.from_head\n}\n' >> "$h/vars.tf"
  printf 'from_head = "placeholder"\n' >> "$h/tests/pr-plan-inert.tfvars"
  # shellcheck disable=SC2016  # literal HCL
  printf 'resource "terraform_data" "old_name" {\n  for_each = toset(["a`b\\n$${{ x }}"])\n}\nresource "terraform_data" "value" {\n  input = "%s-1"\n}\nresource "terraform_data" "map" {\n  input = { "%s" = 1 }\n}\n' "$PLANTED" "$PLANTED" > "$b/r.tf"
  printf 'resource "terraform_data" "new_name" {}\nresource "terraform_data" "extra" {}\nresource "terraform_data" "value" {\n  input = "%s-2"\n}\nresource "terraform_data" "map" {\n  input = { "%s" = 2 }\n}\n' "$PLANTED" "$PLANTED" > "$h/r.tf"
  printf 'x\n' > "$h/"$'cloud-init`a\nb.yml'
  mkdir -p "$h/sentry" && printf '# nested\n' > "$h/sentry/x.tf"
  printf 'x\n' > "$h/some.test.sh"
  build_case

  # --- a cloud-init file only, and a nested root only ---
  new_case quiet
  for side in base head; do
    printf 'resource "terraform_data" "a" {}\n' > "$CASE_DIR/$side/$ROOT/main.tf"
    mkdir -p "$CASE_DIR/$side/$ROOT/sentry"
    printf '# %s\n' "$side" > "$CASE_DIR/$side/$ROOT/cloud-init.yml"
    printf '# %s\n' "$side" > "$CASE_DIR/$side/$ROOT/sentry/main.tf"
  done
  build_case

  # --- new, deleted, deleted without a plan ---
  new_case new
  printf 'resource "terraform_data" "a" {}\n' > "$CASE_DIR/head/$ROOT/main.tf"
  build_case
  new_case deleted
  printf 'resource "terraform_data" "a" {}\n' > "$CASE_DIR/base/$ROOT/main.tf"
  build_case
  new_case deleted-unplanned
  printf 'variable "x" {}\nresource "terraform_data" "a" {\n  input = var.x\n}\n' > "$CASE_DIR/base/$ROOT/main.tf"
  build_case

  # --- the base does not plan; the base carries a sentinel that the PR removes ---
  new_case base-unplanned
  printf 'variable "x" {}\nresource "terraform_data" "a" {\n  input = var.x\n}\n' > "$CASE_DIR/base/$ROOT/main.tf"
  printf 'resource "terraform_data" "headonly" {}\n' > "$CASE_DIR/head/$ROOT/main.tf"
  printf 'reason\n' > "$CASE_DIR/base/$ROOT/.pr-plan-skip"
  build_case

  # --- the head does not plan, and Terraform's error text holds the secret ---
  new_case head-unplanned
  printf 'resource "terraform_data" "a" {}\n' > "$CASE_DIR/base/$ROOT/main.tf"
  printf 'variable "x" {\n  default = "bad"\n  validation {\n    condition     = var.x == "good"\n    error_message = "Refused %s here."\n  }\n}\nresource "terraform_data" "a" {\n  input = var.x\n}\n' "$PLANTED" > "$CASE_DIR/head/$ROOT/main.tf"
  build_case

  # --- the base's init fails; both sides empty; a second remote state; an odd import block ---
  new_case base-init
  printf 'module "m" {\n  source = "./missing"\n}\n' > "$CASE_DIR/base/$ROOT/main.tf"
  printf 'resource "terraform_data" "a" {}\n' > "$CASE_DIR/head/$ROOT/main.tf"
  build_case
  new_case empty
  printf 'locals {\n  a = 1\n}\n' > "$CASE_DIR/base/$ROOT/main.tf"
  printf 'locals {\n  a = 2\n}\n' > "$CASE_DIR/head/$ROOT/main.tf"
  build_case
  new_case second-state
  for side in base head; do printf 'resource "terraform_data" "a" {}\n' > "$CASE_DIR/$side/$ROOT/main.tf"; done
  printf 'data "terraform_remote_state" "sentry" {\n  backend = "local"\n}\ndata "terraform_remote_state" "other" {\n  backend = "local"\n}\n' >> "$CASE_DIR/head/$ROOT/main.tf"
  build_case
  new_case odd-import
  for side in base head; do printf 'resource "terraform_data" "a" {}\n' > "$CASE_DIR/$side/$ROOT/main.tf"; done
  printf 'import {\n  to = terraform_data.a\n  id = "x"\n  }\nresource "terraform_data" "swallowed" {\n}\n' >> "$CASE_DIR/head/$ROOT/main.tf"
  build_case

  # A Terraform wrapper that records its arguments and the names and token of its environment. The script closes the
  # environment, so the wrapper knows its record directory by a relative path from its own location.
  # run_case <run name> <case> <pair directory> [seconds]: rc, log, comment and record land in $WORK/run-<run name>
  make_wrapper() { # <directory>
    assert_fixture_dir "$1"
    mkdir -p "$1/bin"
    {
      printf '#!/usr/bin/env bash\nreal=%q\nrecord=%q\n' "$REAL_TF" "$1"
      cat <<'WRAP'
printf '%s\n' "$*" >> "$record/argv"
compgen -e >> "$record/names"
printf '%s\n' "${TF_VAR_hcloud_token-unset}" >> "$record/token"
if [[ "$1" == show ]]; then "$real" "$@" | tee -a "$record/show.json"; exit "${PIPESTATUS[0]}"; fi
exec "$real" "$@"
WRAP
    } > "$1/bin/terraform"
    chmod +x "$1/bin/terraform"
  }
  LIVE='fixture-live-token-0001'
  run_case() {
    local dir="$WORK/run-$1" pair="$3"
    assert_fixture_dir "$dir"
    mkdir -p "$dir/temp"
    make_wrapper "$dir"
    (
      git_fixture_env "$WORK/case-$2/repo" || exit 2
      cd "$WORK/case-$2/repo" || exit 2
      export RUNNER_TEMP="$dir/temp" PATH="$dir/bin:$PATH" GITHUB_SERVER_URL=https://example.invalid GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=7
      export AWS_ACCESS_KEY_ID=fixture AWS_SECRET_ACCESS_KEY=fixture DOPPLER_TOKEN=fixture GITHUB_TOKEN=fixture TF_CLI_ARGS_plan=-refresh=true
      export TF_VAR_hcloud_token="$LIVE" TF_VAR_doppler_token_tf=p TF_VAR_cf_api_token_r2=p TF_VAR_cf_api_token_r2_soleur=p TF_VAR_github_plan_actions_credential=p
      timeout 300 bash "$pair/$SH_REL" --root "$ROOT" --out "$RUNNER_TEMP/out"
    ) > "$dir/log" 2>&1
    printf '%s' "$?" > "$dir/rc"
  }
  rc_of() { cat "$WORK/run-$1/rc" 2> /dev/null; }
  comment_of() { printf '%s' "$WORK/run-$1/temp/out/comment.md"; }

  # Mutants of the script. Each is run on the one case that must catch it.
  declare -A MUTANT_DIR=() MUTANT_CASE=()
  script_mutant() { # <name> <case> <old> <new> [sh|jq]
    MUTANT_DIR[$1]="$(mutant "$1" "${5:-sh}" "$3" "$4")"
    MUTANT_CASE[$1]="$2"
    landed "$1" "${MUTANT_DIR[$1]}"
  }
  script_mutant "G1.3-error-text" head-unplanned '-out="$WORK/$side.tfplan" "${args[@]}" 2>&1 || rc=$?' \
    '-out="$WORK/$side.tfplan" "${args[@]}" > "$WORK/text" 2>&1 || { rc=$?; jq -Rs "split(\"\n\")" "$WORK/text" > "$WORK/files.json"; JQ_PROGRAM="$WORK/leaky.jq"; sed "s/if .case == \"compared\" or .case == \"base_unplanned\" then/if true then/" "$SCRIPT_DIR/lib/pr-stateless-plan.jq" > "$JQ_PROGRAM"; }'
  script_mutant "G2.1-head-twice" main "extract_side base 'HEAD^1'" 'extract_side base HEAD'
  script_mutant "G2.2-no-backend-override" main 'terraform {\n  backend "local" {}\n}\n' '# none\n'
  script_mutant "G2.3-second-state" second-state '&& "$names" != sentry ]]' '&& "$names" != *sentry* ]]'
  script_mutant "G2.4-first-import-only" main '    !inside && /^[ \t]*import' '    !inside && !once++ && /^[ \t]*import'
  script_mutant "G2.5-open-environment" main '    [[ "$FORWARDED" == *" $name "* ]] || unset' '    [[ "$FORWARDED$name" == *[A-Z]* ]] || unset'
  script_mutant "G2.5-token-argv" main '-input=false -no-color -out=' '-input=false -no-color -var="hcloud_token=${TF_VAR_hcloud_token}" -out='
  script_mutant "G2.6-own-fixture-only" main '  for fixture_side in base head; do' '  for fixture_side in "$side"; do'
  script_mutant "G2.6-base-fixture-only" main '  for fixture_side in base head; do' '  for fixture_side in base; do'
  script_mutant "G2.7-base-plan-red" base-unplanned "so there is no comparison\\n' \"\$(printable \"\$ROOT\")\"
  exit 0" "so there is no comparison\\n' \"\$(printable \"\$ROOT\")\"
  exit 1"
  script_mutant "G2.7-base-init-green" base-init '|| refuse init_failed "terraform init failed on the $side"' '|| return 2'
  script_mutant "G2.8-empty-green" empty '&& "$counts" == "0 0" ]]' '&& "$counts" == "none" ]]'
  script_mutant "G2.9-no-changes" quiet 'The files below may still change a host.' '' jq
  script_mutant "G2.11-skip-honoured" base-unplanned 'base_exists=0 head_exists=0 base_planned=0' \
    '[[ ! -f "$(side_dir base)/.pr-plan-skip" ]] || exit 0
base_exists=0 head_exists=0 base_planned=0'
  script_mutant "G2.12-fence-open" head-unplanned '  log_fence_close
  [[ $rc -eq 0 ]] || return 2' '  [[ $rc -eq 0 ]] || { LOG_TOKEN=""; return 2; }
  log_fence_close'
  script_mutant "G2.13-nested-unnamed" quiet '| select(test("/")) | select(startswith("modules/") | not)' '| select(startswith("modules/"))'
  script_mutant "G2.15-odd-import" odd-import '{ bad = 1; exit }' '{ next }'

  # Bounded parallel runs; every run writes its own directory.
  JOBS=4
  running=0
  start() {
    run_case "$@" &
    running=$((running + 1))
    if [[ $running -ge $JOBS ]]; then wait -n; running=$((running - 1)); fi
  }
  for c in main quiet new deleted deleted-unplanned base-unplanned head-unplanned base-init empty second-state odd-import; do start "$c" "$c" "$REPO_TOP"; done
  for m in "${!MUTANT_DIR[@]}"; do [[ -d "${MUTANT_DIR[$m]}" ]] && start "$m" "${MUTANT_CASE[$m]}" "${MUTANT_DIR[$m]}"; done
  wait

  # --- checks shared by the shipped script and its mutants -------------------------------------------------------------
  fences_closed() { # <run>: every stop-commands marker is closed by its own token on a line of its own
    awk '/^::stop-commands::/ { if (open != "") bad = 1; open = "::" substr($0, 18) "::"; n++; next } open != "" && $0 == open { open = "" }
      END { print (n > 0 && open == "" && !bad) ? "closed" : "open" }' "$WORK/run-$1/log"
  }
  environment_of() { sort -u "$WORK/run-$1/names" | grep -vE '^(_|PWD|OLDPWD|SHLVL)$' | paste -sd' ' -; }
  plan_inputs() { # <run>: the -var-file arguments of each plan call, with the private directory cut
    grep '^plan ' "$WORK/run-$1/argv" | sed -E 's/ -out=[^ ]*//; s#=[^ ]*/pr-stateless-work\.[^/]*/#=#g'
  }
  ENVIRONMENT='CHECKPOINT_DISABLE HOME LC_ALL PATH TF_IN_AUTOMATION TF_PLUGIN_CACHE_DIR TF_VAR_cf_api_token_r2 TF_VAR_cf_api_token_r2_soleur TF_VAR_doppler_token_tf TF_VAR_github_plan_actions_credential TF_VAR_hcloud_token'
  INPUT="plan -refresh=false -lock=false -input=false -no-color -var-file=base/$ROOT/tests/pr-plan-inert.tfvars -var-file=head/$ROOT/tests/pr-plan-inert.tfvars"

  echo "=== the real script: must pass ==="
  C="$(comment_of main)"
  eq "main: green" "$(rc_of main)" "0"
  eq "main: the plan documents held the planted secret" "$(($(grep -o -F "$PLANTED" "$WORK/run-main/show.json" | wc -l) > 0))" "1"
  hasnt "main: the comment holds no planted secret" "$C" "$PLANTED"
  has "main: the ruled sentence" "$C" "$SENTENCE"
  has "main: the headline counts" "$C" "Added 3, removed 1, changed 2."
  has "main: added" "$C" $'terraform_data.extra\nterraform_data.from_head\nterraform_data.new_name'
  has "main: removed, with the hostile key filtered on one line" "$C" 'terraform_data.old_name["a?b?n???? x ??"]'
  has "main: changed attributes are names" "$C" $'terraform_data.map: input\nterraform_data.value: input'
  has "main: the hostile file name is filtered" "$C" 'cloud-init?a?b.yml'
  has "main: both import addresses are recorded" "$C" $'terraform_data.imported\nterraform_data.imported_too["a"]'
  has "main: an unknown attribute that the code sets is listed" "$C" 'terraform_data.after_imports: input'
  has "main: the nested root is named" "$C" "**Changed but not compared here (1)**"
  hasnt "main: a test file is not listed" "$C" "some.test.sh"
  has "main: the run link" "$C" "(https://example.invalid/o/r/actions/runs/7)"
  has "main: the commit ids are the two parents" "$C" "head $(git_fixture_env "$WORK/case-main/repo"; git -C "$WORK/case-main/repo" rev-parse --short=10 'HEAD^2')"
  eq "main: the backend is local on both sides" "$(grep -c '^pr-stateless-plan: side=\(base\|head\) backend=local$' "$WORK/run-main/log")" "2"
  eq "main: Terraform sees the closed environment and nothing else" "$(environment_of main)" "$ENVIRONMENT"
  eq "main: the live token reaches Terraform (positive control)" "$(sort -u "$WORK/run-main/token")" "$LIVE"
  hasnt "main: the live token is on no command line" "$WORK/run-main/argv" "$LIVE"
  eq "main: both sides are planned with both fixtures, in the same order" "$(plan_inputs main)" "$INPUT"$'\n'"$INPUT"
  eq "main: the work directory is gone" "$(find "$WORK/run-main/temp" -mindepth 1 -maxdepth 1 | wc -l)" "1"

  C="$(comment_of quiet)"
  eq "quiet: green" "$(rc_of quiet)" "0"
  has "quiet: the headline warns about the file" "$C" "The files below may still change a host."
  has "quiet: the cloud-init file is listed" "$C" "cloud-init.yml"
  has "quiet: the nested root is named" "$C" $'**Changed but not compared here (1)**\n\n```text\nsentry'
  eq "new root: green" "$(rc_of new)" "0"
  has "new root: all added" "$(comment_of new)" "Added 1, removed 0, changed 0."
  eq "deleted root: green" "$(rc_of deleted)" "0"
  has "deleted root: all removed" "$(comment_of deleted)" "Added 0, removed 1, changed 0."
  eq "deleted root whose base does not plan: green" "$(rc_of deleted-unplanned)" "0"
  has "deleted root whose base does not plan: headline" "$(comment_of deleted-unplanned)" "Root deleted; its base does not plan."
  has "deleted root whose base does not plan: warning" "$WORK/run-deleted-unplanned/log" "::warning title=pr-stateless-plan::"
  eq "base unplanned: green" "$(rc_of base-unplanned)" "0"
  has "base unplanned: headline" "$(comment_of base-unplanned)" "Comparison not available: the base does not plan."
  has "base unplanned (it had a .pr-plan-skip): the head was planned" "$(comment_of base-unplanned)" "terraform_data.headonly"
  has "base unplanned: warning" "$WORK/run-base-unplanned/log" "::warning title=pr-stateless-plan::"

  echo "=== the real script: must refuse ==="
  eq "head unplanned: red" "$(rc_of head-unplanned)" "1"
  has "head unplanned: headline" "$(comment_of head-unplanned)" "The head does not plan without state. See the run log."
  has "head unplanned: the secret is in Terraform's error text" "$WORK/run-head-unplanned/log" "$PLANTED"
  hasnt "head unplanned: and not in the comment" "$(comment_of head-unplanned)" "$PLANTED"
  refused() { # <case> <verdict>
    eq "$1: red" "$(rc_of "$1")" "1"
    has "$1: verdict $2" "$WORK/run-$1/log" "::error title=pr-stateless-plan::verdict=$2 "
    has "$1: the comment says that it did not finish" "$(comment_of "$1")" "The comparison did not finish. See the run log."
  }
  refused base-init init_failed
  refused empty no_resources
  refused second-state undeclared_state_read
  refused odd-import import_not_stripped
  for c in main head-unplanned base-init; do eq "$c: every log fence is closed" "$(fences_closed "$c")" "closed"; done

  # HEAD is not a merge commit
  (git_fixture_env "$WORK/case-new/repo" && cd "$WORK/case-new/repo" && git checkout -q change) || exit 2
  run_case not-a-merge new "$REPO_TOP"
  refused not-a-merge not_a_merge_ref
  # A link planted at the comment's path is replaced, never followed; a path outside RUNNER_TEMP is refused.
  mkdir -p "$WORK/run-link/temp/out" && printf 'untouched' > "$WORK/victim" && ln -s "$WORK/victim" "$WORK/run-link/temp/out/comment.md"
  run_case link not-a-merge "$REPO_TOP" 2> /dev/null; run_case link new "$REPO_TOP"
  eq "a link at the comment's path is replaced by a file" "$([[ -L "$(comment_of link)" ]] && echo link || echo file)" "file"
  eq "and its target is untouched" "$(cat "$WORK/victim")" "untouched"
  outside="$(cd "$WORK/case-quiet/repo" && mkdir -p "$WORK/rt" && RUNNER_TEMP="$WORK/rt" bash "$REPO_TOP/$SH_REL" --root "$ROOT" --out "$WORK/elsewhere" 2>&1)"
  eq "an --out outside RUNNER_TEMP is refused" "$?:$([[ "$outside" == *verdict=out_not_private* ]] && echo named)" "1:named"

  echo "=== the real script: mutants ==="
  red() { # <mutant> <what was seen> <what the shipped script gives>: the mutant must differ
    cases=$((cases + 1))
    if [[ "$2" != "$3" ]]; then pass "$1 RED"; else fail "$1 stayed green ([$2])"; fi
  }
  has "G1.3 RED: Terraform's error text reaches the comment" "$(comment_of G1.3-error-text)" "$PLANTED"
  red "G2.1-head-twice" "$(sed -n 5p "$(comment_of G2.1-head-twice)")" "$(sed -n 5p "$(comment_of main)")"
  red "G2.2-no-backend-override" "$(rc_of G2.2-no-backend-override)" "0"
  red "G2.3-second-state" "$(grep -c 'verdict=undeclared_state_read' "$WORK/run-G2.3-second-state/log")" "1"
  red "G2.4-first-import-only" "$(rc_of G2.4-first-import-only)" "0"
  red "G2.5-open-environment" "$(environment_of G2.5-open-environment)" "$ENVIRONMENT"
  has "G2.5-token-argv RED" "$WORK/run-G2.5-token-argv/argv" "$LIVE"
  red "G2.6-own-fixture-only" "$(plan_inputs G2.6-own-fixture-only)" "$INPUT"$'\n'"$INPUT"
  red "G2.6-base-fixture-only" "$(plan_inputs G2.6-base-fixture-only)" "$INPUT"$'\n'"$INPUT"
  red "G2.7-base-plan-red" "$(rc_of G2.7-base-plan-red)" "0"
  red "G2.7-base-init-green" "$(rc_of G2.7-base-init-green)" "1"
  red "G2.8-empty-green" "$(rc_of G2.8-empty-green)" "1"
  red "G2.9-no-changes" "$(sed -n 5p "$(comment_of G2.9-no-changes)")" "$(sed -n 5p "$(comment_of quiet)")"
  red "G2.11-skip-honoured" "$(grep -c 'terraform_data.headonly' "$(comment_of G2.11-skip-honoured)")" "1"
  red "G2.12-fence-open" "$(fences_closed G2.12-fence-open)" "closed"
  red "G2.13-nested-unnamed" "$(grep -c '^sentry$' "$(comment_of G2.13-nested-unnamed)")" "1"
  red "G2.15-odd-import" "$(grep -c 'has an unexpected shape' "$WORK/run-G2.15-odd-import/log")" "1"
fi

echo
# Measured counts, moved up by hand when rows are added: 51 rows in both modes, 95 more in the full mode.
# FULL_RAN is re-bound here so the floor block stands alone (guard-vacuity-floor mutates only this block).
FULL_RAN="${FULL_RAN:-0}"
MIN_CASES=$((51 + 95 * FULL_RAN))
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'pr-stateless-plan: FAIL (only %d assertions ran; floor %d - the suite may have been truncated)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf 'pr-stateless-plan: FAIL (accounting: passes+fails=%d != cases=%d; a verdict helper was neutered)\n' "$((passes + fails))" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'pr-stateless-plan: FAIL (%d of %d assertions failed)\n' "$fails" "$cases" >&2
  exit 1
fi
printf '%d assertions passed (%s mode)\n' "$cases" "$MODE"
printf 'pr-stateless-plan: PASS\n'
