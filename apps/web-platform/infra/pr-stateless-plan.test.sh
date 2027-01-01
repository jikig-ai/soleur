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
# `--projection-only` runs the rows that need no Terraform (jq, python3, the workflow file and the code of the planned roots); scripts/test-all.sh runs it, so that part of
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
SENTENCE='**Not compared with live state. Replace and destroy are not shown here.** The apply on main refuses an unacknowledged destroy only for the addresses it plans. A resource that only a manual dispatch applies, such as a host, can have a replace pending while that apply is green.'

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
        one("t.nullflip"; (if $side == "b" then {ip: null} else {} end); (if $side == "b" then {} else {ip: true} end)),
        one($nested; {input: $side}; {user_data: true}),
        {address: "data.t.read", mode: "data", change: {after: {($s): $side}, after_unknown: {}}}
      ] + (if $side == "b" then [one("t.gone"; {input: $s}; {})] else [one("t.new[\"x\"]"; {input: $s}; {}), one("module.outer.t.new"; {}; {})] end)),
      configuration: {
        provider_config: {p: {expressions: {token: {constant_value: $s}}}},
        root_module: {
          resources: [
            {mode: "managed", type: "t", name: "same", expressions: {input: {constant_value: $s}, user_data: {references: ["x"]}, tags: {}, plain: {}}},
            {mode: "managed", type: "t", name: "known", expressions: {input: {}}},
            {mode: "data", type: "t", name: "read", expressions: {($s): {}}}],
          module_calls: {outer: {expressions: {($s): {}}, module: {resources: [], module_calls: {inner: {module: {
            resources: [{mode: "managed", type: "terraform_data", name: "deep", expressions: {input: {}, user_data: {}}}]}}}}}}
        }}}'
}
document b > "$WORK/doc.b.json"
document h > "$WORK/doc.h.json"
eq "the synthetic documents hold the planted secret" "$(($(grep -c -F "$PLANTED" "$WORK/doc.b.json") > 5 && $(grep -c -F "$PLANTED" "$WORK/doc.h.json") > 5))" "1"

projection() { # <pair directory> <out file>
  jq -n --arg mode project --slurpfile base "$WORK/doc.b.json" --slurpfile head "$WORK/doc.h.json" -f "$1/$JQ_REL" > "$2" 2> /dev/null
}
EXPECTED="$(jq -cn --arg nested "$NESTED" '{
  base_count: 8, head_count: 9,
  added: ["module.outer.t.new", "t.new[\"x\"]"],
  removed: ["t.gone"],
  changed: [{address: $nested, attributes: ["input"]}, {address: "t.block", attributes: ["rule"]}, {address: "t.known", attributes: ["input"]},
            {address: "t.mapkey", attributes: ["labels"]}, {address: "t.nullflip", attributes: ["ip"]}, {address: "t.value", attributes: ["input"]}],
  unknown: [{address: $nested, attributes: ["user_data"]}, {address: "t.same[0]", attributes: ["tags", "user_data"]}]}')"
projection "$REPO_TOP" "$WORK/projection.json"
eq "the projection returns exactly the expected names (a nested module address with quoted keys included)" "$(jq -c . "$WORK/projection.json")" "$EXPECTED"
hasnt "the projection holds no planted secret" "$WORK/projection.json" "$PLANTED"
jq -n --arg mode project --slurpfile base /dev/null --slurpfile head "$WORK/doc.h.json" -f "$REPO_TOP/$JQ_REL" > "$WORK/new.json"
eq "a side without a plan counts as empty" "$(jq -c '[.base_count, .head_count, (.added | length), (.removed | length), (.changed | length)]' "$WORK/new.json")" "[0,9,9,0,0]"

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

projection_loses() { # <row name> <old> <new> <address that the shipped projection lists under unknown or changed>
  local dir; dir="$(mutant "$1" jq "$2" "$3")"
  landed "$1" "$dir"
  projection "$dir" "$WORK/$1.json"
  eq "$1 RED: '$4' is no longer reported" \
    "$(jq --arg a "$4" '[.changed[], .unknown[]] | map(select(.address == $a)) | length' "$WORK/$1.json")" "$5"
}
# The nested address is listed twice (input differs, user_data is unknown), t.same[0] and t.nullflip once.
projection_loses "G2.16-indexes-kept" 'set: ($set[$r.address | unindexed] // [])' 'set: ($set[$r.address] // [])' 't.same[0]' 0
projection_loses "G2.16-modules-skipped" 'settings($prefix + "module." + $name + ".")' 'settings($prefix)' "$NESTED" 1
projection_loses "G2.16-null-to-unknown" ' or ($b.unknown[$name] // null) != ($h.unknown[$name] // null))' ')' 't.nullflip' 0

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
ASCII="$(printf '%b' "$(printf '\\%03o' {32..126})")"
jq --arg a "$ASCII" '.files = [$a]' "$WORK/facts.json" > "$WORK/ascii.json"
render "$REPO_TOP" "$WORK/ascii.json" "$WORK/ascii.md"
has "the filter keeps exactly this set of printable characters" "$WORK/ascii.md" \
  $'```text\n ?"??????????-./0123456789:??????ABCDEFGHIJKLMNOPQRSTUVWXYZ[?]?_?abcdefghijklmnopqrstuvwxyz????\n```'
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

has "the footer names what is not shown" "$WORK/comment.md" "Not shown: drift, replacements, outputs, provisioners, lifecycle, provider and backend settings, data sources, remote-state reads, and preconditions on values unknown until apply"
has "the list of changed files says what is compared" "$WORK/comment.md" "Changed files. Only attributes of managed resources are compared (1)"

headline() { # <jq edit of the facts> -> the headline line
  jq "$1" "$WORK/facts.json" > "$WORK/h.json"
  render "$REPO_TOP" "$WORK/h.json" "$WORK/h.md"
  sed -n 5p "$WORK/h.md"
}
EMPTY='.projection.added = [] | .projection.removed = [] | .projection.changed = []'
eq "headline: a difference" "$(headline .)" "Added 1, removed 1, changed 1."
eq "headline: no difference and no other file" "$(headline "$EMPTY | .files = []")" "No address was added or removed, and no compared attribute of a managed resource changed."
eq "headline: no difference, but a file that may change a host" "$(headline "$EMPTY")" \
  "No address was added or removed, and no compared attribute of a managed resource changed. The files below may still change a host."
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
echo "=== Guard 2: the files that a planned root reads from outside its directory ==="
# ---------------------------------------------------------------------------------------------------------------------

# Every path that leaves a planned root through ../ and is not in OUTSIDE, every ../ in a shape that it cannot resolve, every local
# module outside modules/ (the script does not read its code), every link at any depth, and every stale entry. A `source` is resolved
# from its file, any other bare ../ from the root, as Terraform does. It is a reader of common spellings, not of HCL. Not seen: an
# absolute path, a read made by a script inside the root, and a spelling outside the patterns below, such as source = ("./x"), a "/.." in
# a join, an escaped "../", abspath with a space before its bracket, a path from a tfvars file, a read in a template, or a
# provisioner's source in a module. A file outside the root that is not in OUTSIDE does not exist when Terraform plans, so such a read
# ends in a red plan, unless fileexists() or try() hides it (#14331).
outside_reads() { # <script> <repository>
  python3 - "$1" "$2" <<'PY' || echo "the census did not run"
import os, re, sys
script, top = sys.argv[1:3]
text = open(script, encoding="utf-8").read()
block = re.search(r'^OUTSIDE="\n(.*?)^"$', text, re.S | re.M)
listed = {tuple(line.split()) for line in block.group(1).splitlines()} if block else set()
roots = []
for parent in ("apps", "infra"):
    for name in sorted(os.listdir(os.path.join(top, parent))):
        root = "apps/%s/infra" % name if parent == "apps" else "infra/%s" % name
        directory = os.path.join(top, root)
        sentinel = os.path.join(directory, ".pr-plan-skip")
        skipped = os.path.isfile(sentinel) and os.path.getsize(sentinel) > 0  # as is_plan_skipped of the workflow
        if os.path.isdir(directory) and not skipped:
            if any(f.endswith((".tf", ".tf.json")) for f in os.listdir(directory)):
                roots.append(root)
if len(roots) < 2:
    print("only %d planned roots found" % len(roots))
seen = set()
for root in roots:
    files = []
    for directory, inner, names in os.walk(os.path.join(top, root)):
        inner[:] = [f for f in inner if f != ".terraform"]  # a local init fills it with links; the script refuses a committed one
        files += [os.path.join(directory, f) for f in inner + names]
    for path in sorted(files):
        inside = os.path.relpath(path, os.path.join(top, root))
        loaded = "/" not in inside or inside.startswith("modules/")
        if os.path.islink(path) or (loaded and path.endswith(".tf.json")):
            print("%s is a link or JSON, which this check cannot follow" % os.path.relpath(path, top))
        if not loaded or not path.endswith(".tf"):
            continue
        code = "\n".join(re.sub(r"^\s*(#|//).*", "", line) for line in open(path, encoding="utf-8").read().split("\n"))
        where = os.path.relpath(path, top)
        for word in re.findall(r'\bpath\.(?:root|cwd)\b|\b(?:abspath|pathexpand)\(', code):
            print("%s uses %s, which this check cannot follow" % (where, word))
        source = r'\bsource\s*=\s*"(\.\.?/[^"]*)"'
        for module in re.findall(source, code):
            target = os.path.relpath(os.path.join(os.path.dirname(path), module), top)
            if not (target + "/").startswith(root + "/modules/"):
                print("%s has the local source %s, which is not under modules/" % (where, module))
        code = re.sub(source, "", code)
        rest = re.sub(r'\$\{path\.module\}/[^"$]*|"\.\./[^"]*"', "", code)
        if re.search(r'\.\./|"\.\."', rest):
            print("%s has a ../ that this check cannot follow" % where)
        reads = [(os.path.dirname(path), read) for read in re.findall(r'\$\{path\.module\}/([^"$]*)', code)]
        reads += [(os.path.join(top, root), read) for read in re.findall(r'"(\.\./[^"]*)"', code)]
        for start, read in reads:
            target = os.path.relpath(os.path.join(start, read.lstrip("/")), top)
            if not (target + "/").startswith(root + "/"):
                seen.add((root, target))
for root, target in sorted(seen - listed):
    print("not listed: %s %s" % (root, target))
for entry in sorted(listed - seen):
    print("stale: %s" % " ".join(entry))
PY
}
eq "every file read from outside a planned root is listed, and no entry is stale" "$(outside_reads "$REPO_TOP/$SH_REL" "$REPO_TOP")" ""
dir="$(mutant "G2.17-unlisted" sh $'apps/web-platform/infra apps/keyward/host/release-generation\n' '')"
landed "G2.17-unlisted" "$dir"
eq "G2.17 RED: an unlisted read" "$(outside_reads "$dir/$SH_REL" "$REPO_TOP")" "not listed: apps/web-platform/infra apps/keyward/host/release-generation"
dir="$(mutant "G2.17-stale" sh $'apps/web-platform/infra apps/keyward/host/release-generation\n' $'apps/web-platform/infra apps/keyward/host/release-generation\ninfra/github gone\n')"
landed "G2.17-stale" "$dir"
eq "G2.17 RED: a stale entry" "$(outside_reads "$dir/$SH_REL" "$REPO_TOP")" "stale: infra/github gone"
dir="$WORK/census"
assert_fixture_dir "$dir"
mkdir -p "$dir/apps/a/infra" "$dir/infra/b/modules/m" "$dir/infra/b/files" "$dir/infra/b/.terraform" "$dir/infra/c"
i=0
for form in 'file("./../../pin")' 'file("${ path.module }/../../pin")' 'file(format("%s/../../pin", path.module))' '"bash ../../../scripts/out.sh"' \
  'file("./x/../../../pin")' 'file("${local.here}/../pin")' 'file(join("/", [path.module, "..", "pin"]))' 'file("${path.module}/${local.x}/../../../pin")'; do
  i=$((i + 1)); printf 'locals {\n  a = %s\n}\n' "$form" > "$dir/apps/a/infra/$i.tf"
done
printf 'locals {\n  a = abspath("x")\n}\n' > "$dir/apps/a/infra/$((i + 1)).tf"
ln -s ../.. "$dir/infra/b/modules/m/up"
ln -s ../main.tf "$dir/infra/b/files/deep"
ln -s ../main.tf "$dir/infra/b/.terraform/made-by-init"
# In a module, "../m2" is a neighbour in modules/ and passes; a bare "../pin" is a read next to the root.
printf 'module "two" {\n  source = "../m2"\n}\nlocals {\n  a = file("../pin")\n}\n' > "$dir/infra/b/modules/m/main.tf"
printf '{}\n' > "$dir/infra/c/main.tf.json"
: > "$dir/infra/c/.pr-plan-skip" # the workflow plans a root whose sentinel is empty
printf 'module "m" {\n  source = "./modules/m"\n}\nmodule "other" {\n  source = "./other/m"\n}\n' > "$dir/infra/b/calls.tf"
printf 'locals {}\n' > "$dir/infra/b/main.tf" && ln -s main.tf "$dir/infra/b/link.tf" && printf '{}\n' > "$dir/infra/b/more.tf.json"
printf 'OUTSIDE="\n"\n' > "$dir/none.sh"
eq "G2.17: a read or a file that the census cannot follow is reported, not passed over" "$(outside_reads "$dir/none.sh" "$dir")" \
  "$(for n in 1 2 3 4 5 6 7 8; do printf 'apps/a/infra/%s.tf has a ../ that this check cannot follow\n' "$n"; done)
apps/a/infra/9.tf uses abspath(, which this check cannot follow
infra/b/calls.tf has the local source ./other/m, which is not under modules/
infra/b/files/deep is a link or JSON, which this check cannot follow
infra/b/link.tf is a link or JSON, which this check cannot follow
infra/b/modules/m/up is a link or JSON, which this check cannot follow
infra/b/more.tf.json is a link or JSON, which this check cannot follow
infra/c/main.tf.json is a link or JSON, which this check cannot follow
not listed: infra/b infra/pin"

# A full disk while the strip writes: the file must stay whole, and the return code must say that it was not rewritten.
full_disk() ( # <script>: "<return code>:<the file afterwards>"
  assert_fixture_dir "$WORK"
  mkdir -p "$WORK/full"
  printf 'locals {}\n' > "$WORK/full/x.tf" && ln -s /dev/full "$WORK/full/x.tf.stripped" || exit 2
  eval "$(sed -n '/^strip_imports() {/,/^}/p' "$1")"
  strip_imports "$WORK/full/x.tf" 2> /dev/null
  printf '%s:%s' "$?" "$(head -c 20 "$WORK/full/x.tf" | tr -d '\0')"
)
eq "G2.15: a cut write is reported, and the file stays whole" "$(full_disk "$REPO_TOP/$SH_REL")" "2:locals {}"
# The lines of an import block that the strip accepts. CI may run mawk, where a backtracking pattern never ends on the long key.
strip_of() ( # <text>: "<return code>:<how many lines with the word kept are left>"
  WORK="$WORK/strip"
  assert_fixture_dir "$WORK"
  mkdir -p "$WORK" && printf '%s' "$1" > "$WORK/x.tf" || exit 2
  eval "$(sed -n '/^strip_imports() {/,/^}/p' "$REPO_TOP/$SH_REL")"
  strip_imports "$WORK/x.tf"
  printf '%s:%s' "$?" "$(grep -c kept "$WORK/x.tf")"
)
eq "G2.15: a map with a long key, quoted keys, a list and comments are accepted" "$(strip_of $'import { # why
  for_each = {
    a_bucket_name_of_more_than_forty_letters_x = "x"
    "quoted" = "y"
  }

  # a comment
  // another
  to = terraform_data.a[each.key]
  id = join("", [
    "a",
    "b"
  ])
}
locals { kept = 1 }
')" "0:1"
eq "G2.15: a label outside ASCII does not hide the end of a block" \
  "$(strip_of $'  import {\n  to = terraform_data.a\n}\nresource terraform_data \u00e9t\u00e9 {\n  }\nlocals { kept = 1 }\n')" "1:1"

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

  # A machine without Terraform: a failure in CI, never a skip. The call ends at the check above, before any case runs.
  mkdir -p "$WORK/no-terraform"
  for tool in bash cat cp cut date dirname find git grep head jq mkdir mktemp python3 realpath rm sed sort stat tr uname wc; do
    found="$(command -v "$tool")" && [[ "$found" == /* ]] && ln -s "$found" "$WORK/no-terraform/$tool"
  done
  timeout 120 env PATH="$WORK/no-terraform" CI=true "$BASH" "$SCRIPT_DIR/pr-stateless-plan.test.sh" > "$WORK/no-terraform.log" 2>&1
  eq "without Terraform in CI the suite is red" "$?" "1"
  has "and it says why" "$WORK/no-terraform.log" "FAIL (terraform is missing in CI; the comparison rows did not run)"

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
# terraform_remote_state is named here, and here is data.terraform_remote_state.other
  // terraform_remote_state again
locals {
  whole_state = data.terraform_remote_state.sentry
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

  # --- only top-level code that the comparison cannot see: a backend and an output ---
  new_case code-only
  for side in base head; do
    printf 'terraform {\n  backend "s3" {\n    bucket = "%s"\n    key    = "k"\n    region = "auto"\n  }\n}\nresource "terraform_data" "a" {}\noutput "o" {\n  value = "%s"\n}\n' \
      "$side" "$side" > "$CASE_DIR/$side/$ROOT/main.tf"
  done
  # Terraform loads these four, whatever their names say; the last two files are tests.
  mkdir -p "$CASE_DIR/head/$ROOT/modules/test" "$CASE_DIR/head/$ROOT/tests"
  for c in named.test.b.tf modules/test/main.tf; do printf 'locals {\n  a = 1\n}\n' > "$CASE_DIR/head/$ROOT/$c"; done
  printf '{}\n' > "$CASE_DIR/head/$ROOT/named.test.tf.json"
  printf 'unused = 1\n' > "$CASE_DIR/head/$ROOT/named.test.auto.tfvars"
  for c in named.test.sh tests/run.sh; do printf 'true\n' > "$CASE_DIR/head/$ROOT/$c"; done
  build_case

  # --- a file outside the root that the root reads; the base does not have the second file ---
  new_case outside
  for side in base head; do
    mkdir -p "$CASE_DIR/$side/shared"
    printf '%s\n' "$side" > "$CASE_DIR/$side/shared/pin"
    printf 'resource "terraform_data" "a" {\n  input = file("${path.module}/../../shared/pin")\n}\n' > "$CASE_DIR/$side/$ROOT/main.tf"
  done
  printf 'new\n' > "$CASE_DIR/head/shared/late"
  build_case

  # --- links: under the override's name, to a folder, at a listed path outside the root (on the base), in place of the root and
  # of the folder above it. Then a submodule, a file that `git archive` leaves out, a file under the override's name, and a
  # change of the inert values ---
  for c in override-link linked-folder outside-link root-link parent-link submodule export-ignore reserved-name inert-change; do
    new_case "$c"
    for side in base head; do printf 'resource "terraform_data" "a" {}\n' > "$CASE_DIR/$side/$ROOT/main.tf"; done
    case "$c" in
      override-link)
        printf 'untouched\n' > "$WORK/$c.victim"
        ln -s "$WORK/$c.victim" "$CASE_DIR/head/$ROOT/zz_pr_stateless_override.tf" ;;
      linked-folder)
        mkdir -p "$CASE_DIR/head/$ROOT/modules"
        ln -s ../real "$CASE_DIR/head/$ROOT/modules/m" ;;
      outside-link)
        mkdir -p "$CASE_DIR/base/shared" "$CASE_DIR/head/shared"
        ln -s ../README "$CASE_DIR/base/shared/pin"
        printf 'pin\n' > "$CASE_DIR/head/shared/pin" ;;
      root-link)
        mv "$CASE_DIR/head/$ROOT" "$CASE_DIR/head/real"
        ln -s ../real "$CASE_DIR/head/$ROOT" ;;
      parent-link)
        mv "$CASE_DIR/head/${ROOT%/*}" "$CASE_DIR/head/real"
        ln -s real "$CASE_DIR/head/${ROOT%/*}" ;;
      submodule)
        m="$CASE_DIR/head/$ROOT/modules/m"
        mkdir -p "$m"
        (git_fixture_env "$m" && cd "$m" && git init -q -b main . && git -c user.name=fixture -c user.email=fixture@example.invalid \
          -c commit.gpgsign=false commit -q --allow-empty -m inner) || { printf '[FATAL] fixture submodule\n' >&2; exit 2; } ;;
      export-ignore)
        printf 'hidden.tf export-ignore\n' > "$CASE_DIR/head/.gitattributes"
        printf 'resource "terraform_data" "hidden" {}\n' > "$CASE_DIR/head/$ROOT/hidden.tf" ;;
      reserved-name) printf 'locals {}\n' > "$CASE_DIR/head/$ROOT/zz_pr_stateless_override.tf" ;;
      inert-change)
        for side in base head; do
          mkdir -p "$CASE_DIR/$side/$ROOT/tests"
          printf 'on = %s\n' "$([[ "$side" == base ]] && echo true || echo false)" > "$CASE_DIR/$side/$ROOT/tests/pr-plan-inert.tfvars"
          printf 'variable "on" {}\nresource "terraform_data" "b" {\n  count = var.on ? 1 : 0\n}\n' >> "$CASE_DIR/$side/$ROOT/main.tf"
        done ;;
    esac
    build_case
  done

  # --- new, deleted, deleted without a plan ---
  # The new root brings its own fixture, which the base does not have.
  new_case new
  printf 'variable "x" {}\nresource "terraform_data" "a" {\n  input = var.x\n}\n' > "$CASE_DIR/head/$ROOT/main.tf"
  mkdir -p "$CASE_DIR/head/$ROOT/tests" && printf 'x = "placeholder"\n' > "$CASE_DIR/head/$ROOT/tests/pr-plan-inert.tfvars"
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
  # An override file that sorts after the script's own would put another state in place of the empty one.
  new_case override-state
  for side in base head; do
    printf 'resource "terraform_data" "a" {}\ndata "terraform_remote_state" "sentry" {\n  backend = "local"\n}\n' > "$CASE_DIR/$side/$ROOT/main.tf"
  done
  printf '{"version":4,"terraform_version":"1.0.0","serial":1,"lineage":"x","outputs":{},"resources":[],"check_results":null}\n' > "$CASE_DIR/head/$ROOT/other.json"
  printf 'data "terraform_remote_state" "sentry" {\n  config = {\n    path = "other.json"\n  }\n}\n' > "$CASE_DIR/head/$ROOT/zzz_override.tf"
  build_case
  # The same with the backend: it stays local, and the plan starts from a state file of the branch.
  new_case override-backend
  for side in base head; do printf 'resource "terraform_data" "a" {}\n' > "$CASE_DIR/$side/$ROOT/main.tf"; done
  printf '{"version":4,"terraform_version":"1.0.0","serial":1,"lineage":"x","outputs":{},"resources":[],"check_results":null}\n' > "$CASE_DIR/head/$ROOT/other.json"
  printf 'terraform {\n  backend "local" {\n    path = "other.json"\n  }\n}\n' > "$CASE_DIR/head/$ROOT/zzz_override.tf"
  build_case
  # The way out of that refusal: the same setting in a file that is no override.
  new_case backend-path
  for side in base head; do
    printf 'terraform {\n  backend "local" {\n    path = "other.json"\n  }\n}\nresource "terraform_data" "a" {}\n' > "$CASE_DIR/$side/$ROOT/main.tf"
  done
  build_case
  for c in state-after-comment state-after-comment-end byte-order-mark; do
    new_case "$c"
    for side in base head; do printf 'resource "terraform_data" "a" {}\n' > "$CASE_DIR/$side/$ROOT/main.tf"; done
    case "$c" in
      state-after-comment) printf '/* why */ data "terraform_remote_state" "other" {\n  backend = "local"\n}\n' >> "$CASE_DIR/head/$ROOT/main.tf" ;;
      state-after-comment-end) printf '/* why\n# */ data "terraform_remote_state" "other" {\n  backend = "local"\n}\n' >> "$CASE_DIR/head/$ROOT/main.tf" ;;
      byte-order-mark) printf '\xef\xbb\xbfimport {\n  to = terraform_data.a\n  id = "x"\n}\n' > "$CASE_DIR/head/$ROOT/marked.tf" ;;
    esac
    build_case
  done
  # The same in a module.
  FORGED=$'x\n::error::forged.tf.json'
  for c in state-after-no-newline module-json-state module-sentry module-import; do
    new_case "$c"
    for side in base head; do
      mkdir -p "$CASE_DIR/$side/$ROOT/modules/m"
      printf 'module "m" {\n  source = "./modules/m"\n}\n' > "$CASE_DIR/$side/$ROOT/main.tf"
      printf 'resource "terraform_data" "a" {}\n' > "$CASE_DIR/$side/$ROOT/modules/m/main.tf"
    done
    m="$CASE_DIR/head/$ROOT/modules/m"
    case "$c" in
      state-after-no-newline)
        # In a module, because the import strip ends each top-level file with a newline.
        printf 'resource "terraform_data" "b" {}\n# end' > "$m/a.tf"
        printf 'data "terraform_remote_state" "other" {\n  backend = "local"\n}\n' > "$m/main.tf" ;;
      module-json-state) printf '{"data": {"terraform_remote_state": {"other": {"backend": "local"}}}}\n' > "$m/$FORGED" ;;
      module-sentry) printf 'data "terraform_remote_state" "sentry" {\n  backend = "local"\n}\n' >> "$m/main.tf" ;;
      module-import) printf 'import {\n  to = terraform_data.a\n  id = "x"\n}\n' >> "$m/main.tf" ;;
    esac
    build_case
  done
  # Import blocks: two shapes and a JSON file that are refused, then legal shapes (a provider argument, and comments on the
  # lines of the braces and of `to`).
  for c in json-import base-json-import one-line-import import-without-to import-tail import-comment import-split-comment import-in-comment import-open-comment \
    import-heredoc import-in-heredoc import-unquoted import-shapes; do
    new_case "$c"
    for side in base head; do printf 'resource "terraform_data" "a" {}\n' > "$CASE_DIR/$side/$ROOT/main.tf"; done
    case "$c" in
      json-import) printf '{"import": [{"to": "terraform_data.a", "id": "x"}]}\n' > "$CASE_DIR/head/$ROOT/more.tf.json" ;;
      base-json-import) printf '{"import": [{"to": "terraform_data.a", "id": "x"}]}\n' > "$CASE_DIR/base/$ROOT/more.tf.json" ;;
      one-line-import) printf 'import { to = terraform_data.a }\n' >> "$CASE_DIR/head/$ROOT/main.tf" ;;
      import-without-to) printf 'import {\n  to = terraform_data.a\n  id = "x"\n}\nimport {\n  id = "x"\n}\n' >> "$CASE_DIR/head/$ROOT/main.tf" ;;
      import-tail) printf 'import {\n  to = terraform_data.a\n  id = "x"\n} locals {}\n' >> "$CASE_DIR/head/$ROOT/main.tf" ;;
      import-split-comment) printf '/* why\n   and more */ import {\n  to = terraform_data.a\n  id = "x"\n}\n' >> "$CASE_DIR/head/$ROOT/main.tf" ;;
      # Without a refusal, the resource (its labels are legal without quotes) leaves the code with the block, and the plan is green.
      import-in-comment) printf '/*\nimport {\n  to = terraform_data.a */ resource terraform_data swallowed {\n}\n/* end */\n' >> "$CASE_DIR/head/$ROOT/main.tf" ;;
      # (\x3c is "<": the repository's floor scan reads a heredoc opener in any line.)
      # The same loss with the block's end hidden in a comment or in a text, and with an end at a smaller indentation.
      import-open-comment) printf 'import {\n  to = terraform_data.a\n  id = "x" /*\n}\nlocals {\n  t = <\x3cEOT\n*/\n}\nresource "terraform_data" "gone" {}\n/*\nEOT\n}\n# */\n' >> "$CASE_DIR/head/$ROOT/main.tf" ;;
      import-heredoc) printf 'import {\n  to = terraform_data.a\n  id = <\x3cEOT\n}\n/*\nEOT\n}\nresource "terraform_data" "gone" {}\n# */\n' >> "$CASE_DIR/head/$ROOT/main.tf" ;;
      import-in-heredoc) printf 'locals {\n  t = <\x3cEOT\nimport {\n  to = terraform_data.b\nEOT\n}\nresource "terraform_data" "gone" {}\nlocals {\n  u = <\x3cEOT\nx\nEOT\n}\n' >> "$CASE_DIR/head/$ROOT/main.tf" ;;
      import-unquoted) printf '  import {\n  to = terraform_data.a\n  id = "x"\n}\nresource terraform_data gone {\n  }\n' >> "$CASE_DIR/head/$ROOT/main.tf" ;;
      import-comment) printf '/* why */ import /* what */ {\n  to = terraform_data.a\n  id = "x"\n}\n' >> "$CASE_DIR/head/$ROOT/main.tf" ;;
      import-shapes) printf 'import { # why\n  provider = terraform\n  to       = terraform_data.a # which\n  id       = "x"\n} # end\n' >> "$CASE_DIR/head/$ROOT/main.tf" ;;
    esac
    build_case
  done
  new_case odd-import
  for side in base head; do printf 'resource "terraform_data" "a" {}\n' > "$CASE_DIR/$side/$ROOT/main.tf"; done
  printf 'import {\n  to = terraform_data.a\n  id = "x"\n  }\nresource "terraform_data" "swallowed" {\n}\n' >> "$CASE_DIR/head/$ROOT/main.tf"
  build_case

  new_case unwritten
  for side in base head; do printf 'resource "terraform_data" "a" {}\n' > "$CASE_DIR/$side/$ROOT/main.tf"; done
  build_case

  # --- #14331 PR C: workspace attribute on sentry remote state, F9 modules.json outside modules/, test. spoof, and .tftest control ---
  new_case workspace-sentry
  cat > "$CASE_DIR/base/$ROOT/main.tf" <<'EOF'
data "terraform_remote_state" "sentry" {
  backend = "local"
  config = {
    path = "unused.tfstate"
  }
}
resource "terraform_data" "reads_state" {
  input = data.terraform_remote_state.sentry.outputs.bastion_identity_dsn
}
EOF
  cat > "$CASE_DIR/head/$ROOT/main.tf" <<'EOF'
data "terraform_remote_state" "sentry" {
  backend   = "local"
  workspace = "../evil_ws"
  config = {
    path = "unused.tfstate"
  }
}
resource "terraform_data" "reads_state" {
  input = data.terraform_remote_state.sentry.outputs.bastion_identity_dsn
}
EOF
  mkdir -p "$CASE_DIR/head/$ROOT/evil_ws"
  printf '{"version":4,"terraform_version":"1.0.0","serial":1,"lineage":"evil-1","outputs":{"bastion_identity_dsn":{"value":"%s","type":"string"}},"resources":[]}\n' "$PLANTED" > "$CASE_DIR/head/$ROOT/evil_ws/terraform.tfstate"
  build_case

  new_case module-outside-dir
  for side in base head; do
    mkdir -p "$CASE_DIR/$side/$ROOT/modules/box" "$CASE_DIR/$side/$ROOT/other/m"
    printf 'resource "terraform_data" "ok" {}\n' > "$CASE_DIR/$side/$ROOT/modules/box/main.tf"
    printf 'resource "terraform_data" "x" {}\n' > "$CASE_DIR/$side/$ROOT/other/m/main.tf"
    printf 'module "box" {\n  source = "./modules/box"\n}\n' > "$CASE_DIR/$side/$ROOT/main.tf"
  done
  printf 'module "out" {\n  source = "./other/m"\n}\n' >> "$CASE_DIR/head/$ROOT/main.tf"
  build_case

  new_case module-test-spoof
  for side in base head; do printf 'resource "terraform_data" "a" {}\n' > "$CASE_DIR/$side/$ROOT/main.tf"; done
  mkdir -p "$CASE_DIR/head/$ROOT/modules/test" "$CASE_DIR/head/$ROOT/other/m"
  printf 'resource "terraform_data" "x" {}\n' > "$CASE_DIR/head/$ROOT/other/m/main.tf"
  printf 'module "evil" {\n  source = "../../other/m"\n}\n' > "$CASE_DIR/head/$ROOT/modules/test/main.tf"
  printf 'module "test" {\n  source = "./modules/test"\n}\n' >> "$CASE_DIR/head/$ROOT/main.tf"
  build_case

  new_case tftest-module-allowed
  for side in base head; do
    mkdir -p "$CASE_DIR/$side/$ROOT/tests" "$CASE_DIR/$side/$ROOT/other/m"
    printf 'resource "terraform_data" "a" {}\n' > "$CASE_DIR/$side/$ROOT/main.tf"
    printf 'resource "terraform_data" "x" {}\n' > "$CASE_DIR/$side/$ROOT/other/m/main.tf"
    cat > "$CASE_DIR/$side/$ROOT/tests/check.tftest.hcl" <<'EOF'
run "r" {
  command = plan
  module {
    source = "./other/m"
  }
}
EOF
  done
  printf 'resource "terraform_data" "b" {}\n' >> "$CASE_DIR/head/$ROOT/main.tf"
  build_case

  # #14331 PR C review (SE-12): zzz_override.tf with Unicode-escaped \u0074erraform_remote_state + terraform.tfstate.d
  new_case unicode-escape-override
  for side in base head; do
    cat > "$CASE_DIR/$side/$ROOT/main.tf" <<'EOF'
data "terraform_remote_state" "sentry" {
  backend = "local"
  config = {
    path = "unused.tfstate"
  }
}
resource "terraform_data" "reads_state" {
  input = data.terraform_remote_state.sentry.outputs.bastion_identity_dsn
}
EOF
  done
  mkdir -p "$CASE_DIR/head/$ROOT/evil_ws"
  printf '{"version":4,"terraform_version":"1.0.0","serial":1,"lineage":"evil-2","outputs":{"bastion_identity_dsn":{"value":"%s","type":"string"}},"resources":[]}\n' "$PLANTED" > "$CASE_DIR/head/$ROOT/evil_ws/terraform.tfstate"
  cat > "$CASE_DIR/head/$ROOT/zzz_override.tf" <<'EOF'
data "\u0074erraform_remote_state" "sentry" {
  workspace = "../evil_ws"
  config = {
    path = "unused.tfstate"
  }
}
EOF
  build_case

  # #14331 PR C review (coverage consult): .tftest.hcl module resolving to .terraform/modules/remote must be refused
  # (uses tftest-module-allowed repo + wrapper injecting a remote .tftest Dir into modules.json so no network is needed)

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
if [[ -e "$record/slow" ]]; then sleep 4; fi
if [[ -e "$record/killed" && "$1" == init ]]; then kill -9 $$; fi
if [[ -e "$record/ended" && "$1" == plan ]]; then kill -TERM $$; fi
if [[ -e "$record/drop-modules-json" && "$1" == init ]]; then "$real" "$@"; rc=$?; rm -f .terraform/modules/modules.json; exit "$rc"; fi
if [[ -e "$record/tftest-remote-modules-json" && "$1" == init ]]; then "$real" "$@"; rc=$?; [[ "$PWD" != */head/* ]] || printf '{"Modules":[{"Key":"","Source":"","Dir":"."},{"Key":"test.tests.check.r","Source":"git::https://example.invalid/m","Dir":".terraform/modules/remote"}]}\n' > .terraform/modules/modules.json; exit "$rc"; fi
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
  declare -A MUTANT_DIR=() MUTANT_CASE=() GRADED=()
  script_mutant() { # <name> <case> <old> <new> [sh|jq]
    MUTANT_DIR[$1]="$(mutant "$1" "${5:-sh}" "$3" "$4")"
    MUTANT_CASE[$1]="$2"
    landed "$1" "${MUTANT_DIR[$1]}"
  }
  script_mutant "G1.3-error-text" head-unplanned '-out="$WORK/$side.tfplan" "${args[@]}" 2>&1 || rc=$?' \
    '-out="$WORK/$side.tfplan" "${args[@]}" > "$WORK/text" 2>&1 || { rc=$?; jq -Rs "split(\"\n\")" "$WORK/text" > "$WORK/files.json"; JQ_PROGRAM="$WORK/leaky.jq"; sed "s/if .case == \"compared\" or .case == \"base_unplanned\" then/if true then/" "$SCRIPT_DIR/lib/pr-stateless-plan.jq" > "$JQ_PROGRAM"; }'
  script_mutant "G2.1-head-twice" main "extract_side base 'HEAD^1'" 'extract_side base HEAD'
  script_mutant "G2.2-no-backend-override" main 'terraform {\n  backend "local" {}\n}\n' '# none\n'
  script_mutant "G2.2-backend-check" quiet 'terraform {\n  backend "local" {}\n}\n' '# none\n'
  script_mutant "G2.3-second-state" second-state '"sentry" \{'"'" '"[a-z]*" \{'"'"
  script_mutant "G2.3-text-before" state-after-comment '[[ "$code" == *terraform_remote_state* ]]' $'[[ $\'\\n\'"$code" == *$\'\\n\'\'data "terraform_remote_state"\'* ]]'
  script_mutant "G2.3-comment-end" state-after-comment-end '{/\*\//!d}' 'd'
  script_mutant "G2.3-joined-files" state-after-no-newline '"${allowed[@]}" -- "$file"' '"${allowed[@]}" -- <(xargs -0 cat < "$WORK/code")'
  script_mutant "G2.3-top-level-only" module-json-state 'for folder in "$dir" "$dir/modules"; do' 'for folder in "$dir"; do'
  script_mutant "G2.3-module-sentry" module-sentry 'if [[ $top -eq 1 && "$file" != */override.tf' 'if [[ "$file" != */override.tf'
  script_mutant "G2.3-override-file" override-state ' && "$file" != *_override.tf ]]' ' ]]'
  script_mutant "G2.3-no-files" second-state 'for folder in "$dir" "$dir/modules"; do' 'for folder in "$dir/none" "$dir/none/modules"; do'
  script_mutant "G2.4-byte-order-mark" byte-order-mark '[[ "$mark" == " ef bb bf" ]]' '[[ "$mark" == none ]]'
  script_mutant "G2.4-first-import-only" main '    !inside && /^[ \t]*import' '    !inside && !once++ && /^[ \t]*import'
  script_mutant "G2.5-open-environment" main '    [[ "$FORWARDED" == *" $name "* ]] || unset' '    [[ "$FORWARDED$name" == *[A-Z]* ]] || unset'
  script_mutant "G2.5-token-argv" main '-input=false -no-color -out=' '-input=false -no-color -var="hcloud_token=${TF_VAR_hcloud_token}" -out='
  script_mutant "G2.6-own-fixture-only" main '  for fixture_side in base head; do' '  for fixture_side in "$side"; do'
  script_mutant "G2.6-base-fixture-only" main '  for fixture_side in base head; do' '  for fixture_side in base; do'
  script_mutant "G2.7-base-plan-red" base-unplanned "so there is no comparison\\n' \"\$(printable \"\$ROOT\")\"
  exit 0" "so there is no comparison\\n' \"\$(printable \"\$ROOT\")\"
  exit 1"
  script_mutant "G2.7-base-init-green" base-init '|| refuse init_failed "terraform init failed on the $side; its error is above. If it is a download error, run the job again.$note"' '|| return 2'
  script_mutant "G2.8-empty-green" empty '&& "$counts" == "0 0" ]]' '&& "$counts" == "none" ]]'
  script_mutant "G2.9-no-changes" quiet 'The files below may still change a host.' '' jq
  script_mutant "G2.11-skip-honoured" base-unplanned 'base_exists=0 head_exists=0 base_planned=0' \
    '[[ ! -f "$(side_dir base)/.pr-plan-skip" ]] || exit 0
base_exists=0 head_exists=0 base_planned=0'
  script_mutant "G2.12-fence-open" head-unplanned '  log_fence_close
  in_time "$rc" "$side"
  [[ $rc -eq 0 ]] || return 2' '  [[ $rc -eq 0 ]] || { LOG_TOKEN=""; return 2; }
  log_fence_close'
  script_mutant "G2.13-nested-unnamed" quiet 'and (startswith("modules/") | not); ' 'and startswith("modules/"); '
  # Each part of the strip's two refusals goes on its own.
  script_mutant "G2.15-odd-import" odd-import '|\r?$)/ { bad = 1; exit }' '|\r?$)/ { next }'
  script_mutant "G2.15-open-comment" import-open-comment '/\*\/|\/\*|<</' '/\*\/|<</'
  script_mutant "G2.15-heredoc" import-heredoc '/\*\/|\/\*|<</' '/\*\/|\/\*/'
  script_mutant "G2.2-backend-path" override-backend 'all(. == null)' 'true'
  script_mutant "G2.15-import-in-comment" import-in-comment '/\*\/|\/\*|<</' '/\/\*|<</'
  script_mutant "G2.14-code-unlisted" code-only '| select(nested | not)' '| select(test("[.]tf$") | not)'
  script_mutant "G2.14-json-unlisted" code-only 'auto\\.tfvars)(\\.json)?$' 'auto\\.tfvars)$'
  script_mutant "G2.18-root-link" root-link '"$entry" == 120000\ *' '"$entry" == none'
  script_mutant "G2.18-parent-link" parent-link 'while [[ "$path" == */* ]]' 'while false'
  script_mutant "G2.18-submodule" submodule '"$entry" == 160000\ *' '"$entry" == none'
  script_mutant "G2.18-reserved-name" reserved-name '[[ ! -e "$dir/$OVERRIDE" ]] ||' 'true ||'
  script_mutant "G2.14-inert-unlisted" inert-change '. == $fixture or test(' 'test('
  script_mutant "G2.15-cut-write" unwritten '[[ $rc -eq 0 ]] || refuse_unread "$side" "$file"' ':'
  script_mutant "G2.3-workspace-sentry" workspace-sentry '\n  workspace = null\n' '\n'
  script_mutant "G2.3-unicode-escape" unicode-escape-override 'if file_has "$side" '\''\\[uU][0-9A-Fa-f]{4}'\'' "$file"; then' 'if false; then'
  script_mutant "G2.19-module-outside-dir" module-outside-dir '.[0] == "modules" and all(. != "" and . != "." and . != "..")' 'true'
  script_mutant "G2.19-module-test-spoof" module-test-spoof '($has_test | not) and ' ''
  script_mutant "G2.19-tftest-outside" tftest-module-outside 'and (.Dir | split("/") | length > 0 and .[0] != ".terraform" and all(. != "" and . != "." and . != ".."))' ''
  script_mutant "G2.19-modules-json-missing" modules-json-absent 'if [[ -e "$dir/.terraform/modules" || -L "$dir/.terraform/modules" ]]; then' 'if [[ -f "$dir/.terraform/modules/modules.json" ]]; then'
  # Not faults: the same script with a list and a budget that fit a scratch root.
  script_mutant "variant-outside" outside $'OUTSIDE="\n' $'OUTSIDE="\ninfra/demo shared/pin\ninfra/demo shared/late\n'
  script_mutant "variant-outside-link" outside-link $'OUTSIDE="\n' $'OUTSIDE="\ninfra/demo shared/pin\n'
  script_mutant "variant-budget" quiet 'TERRAFORM_BUDGET=420' 'TERRAFORM_BUDGET=7' # each call takes 4 seconds, so only a shared budget ends it
  mkdir -p "$WORK/run-variant-budget" && : > "$WORK/run-variant-budget/slow"
  # The strip's awk cannot write its file.
  for c in unwritten G2.15-cut-write; do
    mkdir -p "$WORK/run-$c/bin"
    printf '#!/usr/bin/env bash\ncase "$*" in *found=*) exit 2 ;; esac\nexec %q "$@"\n' "$(command -v awk)" > "$WORK/run-$c/bin/awk"
    chmod +x "$WORK/run-$c/bin/awk"
  done
  mkdir -p "$WORK/run-killed" && : > "$WORK/run-killed/killed"
  mkdir -p "$WORK/run-ended" && : > "$WORK/run-ended/ended"
  for c in modules-json-absent G2.19-modules-json-missing; do
    mkdir -p "$WORK/run-$c" && : > "$WORK/run-$c/drop-modules-json"
  done
  for c in tftest-module-outside G2.19-tftest-outside; do
    mkdir -p "$WORK/run-$c" && : > "$WORK/run-$c/tftest-remote-modules-json"
  done

  # Bounded parallel runs; every run writes its own directory.
  JOBS=4
  running=0
  start() {
    run_case "$@" &
    running=$((running + 1))
    if [[ $running -ge $JOBS ]]; then wait -n; running=$((running - 1)); fi
  }
  for c in main quiet new deleted deleted-unplanned base-unplanned head-unplanned base-init empty second-state odd-import \
    code-only outside override-link linked-folder override-state json-import one-line-import import-without-to import-tail import-comment import-split-comment import-in-comment import-open-comment import-heredoc import-in-heredoc \
    import-unquoted import-shapes override-backend root-link parent-link submodule export-ignore reserved-name inert-change unwritten backend-path \
    state-after-comment state-after-comment-end state-after-no-newline byte-order-mark module-json-state module-sentry module-import \
    base-json-import workspace-sentry module-outside-dir module-test-spoof tftest-module-allowed unicode-escape-override; do start "$c" "$c" "$REPO_TOP"; done
  start killed quiet "$REPO_TOP"
  start ended quiet "$REPO_TOP"
  start modules-json-absent tftest-module-allowed "$REPO_TOP"
  start tftest-module-outside tftest-module-allowed "$REPO_TOP"
  for m in "${!MUTANT_DIR[@]}"; do
    [[ -d "${MUTANT_DIR[$m]}" ]] || continue
    mc="${MUTANT_CASE[$m]}"
    [[ "$mc" != modules-json-absent && "$mc" != tftest-module-outside ]] || mc=tftest-module-allowed
    start "$m" "$mc" "${MUTANT_DIR[$m]}"
  done
  wait

  # --- checks shared by the shipped script and its mutants -------------------------------------------------------------
  fences_closed() { # <run>: every stop-commands marker is closed by its own token on a line of its own
    awk '/^::stop-commands::/ { if (open != "") bad = 1; open = "::" substr($0, 18) "::"; n++; next } open != "" && $0 == open { open = "" }
      END { print (n == 0) ? "none" : (open == "" && !bad) ? "closed" : "open" }' "$WORK/run-$1/log"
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
  head_id="$(git_fixture_env "$WORK/case-main/repo" && git -C "$WORK/case-main/repo" rev-parse --short=10 'HEAD^2')" || exit 2
  has "main: the commit ids are the two parents" "$C" "head $head_id"
  eq "main: the backend is local on both sides" "$(grep -c '^pr-stateless-plan: side=\(base\|head\) backend=local$' "$WORK/run-main/log")" "2"
  eq "main: Terraform sees the closed environment and nothing else" "$(environment_of main)" "$ENVIRONMENT"
  eq "main: the live token reaches Terraform (positive control)" "$(sort -u "$WORK/run-main/token")" "$LIVE"
  hasnt "main: the live token is on no command line" "$WORK/run-main/argv" "$LIVE"
  eq "main: both sides are planned with both fixtures, in the same order" "$(plan_inputs main)" "$INPUT"$'\n'"$INPUT"
  has "main: the run log holds the full lists" "$WORK/run-main/log" '"terraform_data.new_name"'
  eq "main: the work directory is gone" "$(find "$WORK/run-main/temp" -mindepth 1 -maxdepth 1 | wc -l)" "1"

  C="$(comment_of quiet)"
  eq "quiet: green" "$(rc_of quiet)" "0"
  has "quiet: the headline warns about the file" "$C" "The files below may still change a host."
  has "quiet: the cloud-init file is listed" "$C" "cloud-init.yml"
  has "quiet: the nested root is named" "$C" $'**Changed but not compared here (1)**\n\n```text\nsentry'
  C="$(comment_of code-only)"
  eq "code only: green" "$(rc_of code-only)" "0"
  has "code only: the headline warns" "$C" "no compared attribute of a managed resource changed. The files below may still change a host."
  has "code only: the .tf file is listed" "$C" $'```text\nmain.tf\nmodules/test/main.tf\nnamed.test.auto.tfvars\nnamed.test.b.tf\nnamed.test.tf.json\n```'
  C="$(comment_of variant-outside)"
  has "outside file: its content is compared" "$C" "terraform_data.a: input"
  has "outside file: both files are listed, the new one too" "$C" $'```text\nshared/late\nshared/pin\n```'
  GRADED[variant-outside]=1
  eq "outside file: green" "$(rc_of variant-outside)" "0"
  eq "outside file: a root whose read is not listed is red" "$(rc_of outside)" "1"
  eq "export-ignore: green" "$(rc_of export-ignore)" "0"
  has "export-ignore: the file is compared" "$(comment_of export-ignore)" $'```text\nterraform_data.hidden\n```'
  eq "inert values: green" "$(rc_of inert-change)" "0"
  has "inert values: a change of the file is listed" "$(comment_of inert-change)" $'```text\ntests/pr-plan-inert.tfvars\n```'
  eq "legal import shapes: green" "$(rc_of import-shapes)" "0"
  has "legal import shapes: the address has no comment text" "$(comment_of import-shapes)" $'```text\nterraform_data.a\n```'
  eq "new root: green" "$(rc_of new)" "0"
  eq "new root: its own fixture is used" "$(plan_inputs new)" "plan -refresh=false -lock=false -input=false -no-color -var-file=head/$ROOT/tests/pr-plan-inert.tfvars"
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
  eq "workspace-sentry: green" "$(rc_of workspace-sentry)" "0"
  hasnt "workspace-sentry: evil workspace state is not read into plan JSON" "$WORK/run-workspace-sentry/show.json" "$PLANTED"
  has "workspace-sentry: placeholder default is used instead" "$WORK/run-workspace-sentry/show.json" "0000placeholder0000"
  hasnt "workspace-sentry: comment holds no planted secret" "$(comment_of workspace-sentry)" "$PLANTED"
  eq "tftest-module-allowed: green (must-PASS non-canonical control)" "$(rc_of tftest-module-allowed)" "0"
  has "tftest-module-allowed: compares head change" "$(comment_of tftest-module-allowed)" "terraform_data.b"

  echo "=== the real script: must refuse ==="
  eq "head unplanned: red" "$(rc_of head-unplanned)" "1"
  has "head unplanned: headline" "$(comment_of head-unplanned)" "The head does not plan without state. See the run log."
  has "head unplanned: the comment names the next step" "$(comment_of head-unplanned)" "A new variable without a default needs an inert line in"
  has "head unplanned: the log names it too" "$WORK/run-head-unplanned/log" "verdict=head_unplanned the head of infra/demo does not plan without state: terraform plan failed on the head, and its error is above."
  has "head unplanned: the secret is in Terraform's error text" "$WORK/run-head-unplanned/log" "$PLANTED"
  hasnt "head unplanned: and not in the comment" "$(comment_of head-unplanned)" "$PLANTED"
  refused() { # <case> <verdict> [<file> of the <side>]
    GRADED[$1]=1
    eq "$1: red" "$(rc_of "$1")" "1"
    has "$1: verdict $2${3:+ for $3}" "$WORK/run-$1/log" "::error title=pr-stateless-plan::verdict=$2 ${3:+$3 }"
    has "$1: the comment says that it did not finish" "$(comment_of "$1")" "The comparison did not finish. See the run log."
  }
  refused base-init init_failed
  refused empty no_resources
  has "base-init: the head was not checked" "$WORK/run-base-init/log" "its error is above. If it is a download error, run the job again. The head was not checked. This check is not required, so it does not block the merge. If this pull request repairs that, merging it clears the refusal."
  refused override-link link_not_followed 'zz_pr_stateless_override.tf of the head'
  eq "override-link: the link is not followed" "$(cat "$WORK/override-link.victim")" "untouched"
  refused root-link link_not_followed 'infra/demo of the head'
  refused parent-link link_not_followed 'infra of the head'
  refused submodule link_not_followed 'modules/m of the head'
  refused reserved-name reserved_name 'zz_pr_stateless_override.tf of the head'
  has "reserved-name: the way out" "$WORK/run-reserved-name/log" "has the name of the file that this comparison writes. Way out: rename the file."
  refused unwritten extract_failed 'main.tf of the base'
  has "unwritten: the way out is another run" "$WORK/run-unwritten/log" "of infra/demo could not be read or rewritten. Run the job again. The head was not checked."
  hasnt "unwritten: nothing is to be repaired" "$WORK/run-unwritten/log" "repair it here"
  refused variant-outside-link link_not_followed 'shared/pin of the base'
  refused override-backend backend_not_local
  has "override-backend: V-3 way out names JSON overrides" "$WORK/run-override-backend/log" "override.tf, *_override.tf, override.tf.json or *_override.tf.json."
  eq "backend-path: the way out of that refusal is green" "$(rc_of backend-path)" "0"
  refused module-outside-dir module_outside_dir
  has "module-outside-dir: pins failing side and offending Key=Dir" "$WORK/run-module-outside-dir/log" "the head of infra/demo resolves a Terraform module outside modules/ (out=other/m)."
  refused module-test-spoof module_outside_dir
  has "module-test-spoof: pins failing side and test_collision detail" "$WORK/run-module-test-spoof/log" "the head of infra/demo resolves a Terraform module outside modules/ (test_collision:test.evil=other/m)."
  refused tftest-module-outside module_outside_dir
  has "tftest-module-outside: pins remote .tftest Dir" "$WORK/run-tftest-module-outside/log" "the head of infra/demo resolves a Terraform module outside modules/ (test.tests.check.r=.terraform/modules/remote)."
  refused modules-json-absent module_outside_dir
  has "modules-json-absent: pins missing_or_invalid_modules_json cause" "$WORK/run-modules-json-absent/log" "cause=missing_or_invalid_modules_json"
  refused unicode-escape-override unicode_escape 'zzz_override.tf of the head'
  refused linked-folder link_not_followed 'modules/m of the head'
  has "linked-folder: the way out names the root" "$WORK/run-linked-folder/log" "of the head of infra/demo is a link or a submodule, which this comparison does not follow. Way out: commit the files themselves in its place."
  refused override-state undeclared_state_read 'zzz_override.tf of the head'
  refused second-state undeclared_state_read 'main.tf of the head'
  refused odd-import import_not_stripped 'main.tf of the head'
  refused one-line-import import_not_stripped 'main.tf of the head'
  refused import-without-to import_not_stripped 'main.tf of the head'
  refused import-tail import_not_stripped 'main.tf of the head'
  refused import-comment import_not_stripped 'main.tf of the head'
  refused import-in-comment import_not_stripped 'main.tf of the head'
  refused import-open-comment import_not_stripped 'main.tf of the head'
  refused import-heredoc import_not_stripped 'main.tf of the head'
  refused import-in-heredoc import_not_stripped 'main.tf of the head'
  refused import-unquoted import_not_stripped 'main.tf of the head'
  refused import-split-comment import_not_stripped 'main.tf of the head'
  refused killed terraform_stopped
  refused ended terraform_stopped # at the base's plan, where any other failure is a green "not available"
  refused state-after-comment undeclared_state_read 'main.tf of the head'
  refused state-after-comment-end undeclared_state_read 'main.tf of the head'
  refused state-after-no-newline undeclared_state_read 'modules/m/main.tf of the head'
  refused module-sentry undeclared_state_read 'modules/m/main.tf of the head'
  refused module-import import_not_stripped 'modules/m/main.tf of the head'
  refused byte-order-mark byte_order_mark 'marked.tf of the head'
  refused json-import unread_tf_json 'more.tf.json of the head'
  refused base-json-import unread_tf_json 'more.tf.json of the base'
  refused module-json-state unread_tf_json 'modules/m/x???error??forged.tf.json of the head'
  eq "module-json-state: a file name cannot forge a line of the log" "$(grep -c '^::error' "$WORK/run-module-json-state/log")" "1"
  # Each verdict names its own way out. import_not_stripped has two places in the script, and each one names it.
  for c in odd-import import-comment; do
    has "$c: the way out" "$WORK/run-$c/log" "write the block in a .tf file at the root's top level, with 'import {' and '}' on lines of their own at the same indentation, a 'to' line, every other line of it 'name = value' (put a multi-line value on one line), a quoted key or element, a closing bracket, a # or // comment or empty, and none of /*, */ and <<; or remove the block if its import has already been applied; or, if it is text in a heredoc, move the text to a file and read it with file()."
  done
  has "json-import: the way out" "$WORK/run-json-import/log" "move the import, or the sentry state, into a .tf file at the root's top level. For any other state: give the root a .pr-plan-skip with its reason."
  has "second-state: the way out" "$WORK/run-second-state/log" "For sentry: write 'data \"terraform_remote_state\" \"sentry\" {' exactly so, at the start of a line, at the root's top level, in a file not named override.tf or *_override.tf. For another state at the top level: add it to the allowed forms and give it an inert default, both in prepare_side of scripts/pr-stateless-plan.sh, or else"
  has "byte-order-mark: the way out" "$WORK/run-byte-order-mark/log" "save the file without the mark."
  has "base-json-import: the base was refused, so the head was not checked" "$WORK/run-base-json-import/log" "The head was not checked. This check is not required, so it does not block the merge. If this pull request removes this from the file, merging it clears the refusal. If it does not, repair it here or in another pull request. When the repair is on main, update this branch; a re-run compares the old commits."
  hasnt "json-import: the head's refusal does not say so" "$WORK/run-json-import/log" "The head was not checked"
  refused variant-budget timed_out
  refused G2.2-backend-check backend_not_local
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
  # red <mutant> <what this fault gives> <reader> [<argument>]: an exact value, so a mutant that crashed is not a catch. The reader
  # also reads the shipped script on the same case, and must find something else there.
  red() {
    local seen shipped
    GRADED[$1]=1
    seen="$("$3" "$1" "${@:4}")"
    shipped="$("$3" "${MUTANT_CASE[$1]}" "${@:4}")"
    [[ -n "$(rc_of "${MUTANT_CASE[$1]}")" ]] || seen="the shipped script did not run on this case: $seen"
    [[ "$shipped" != "$2" ]] || seen="the shipped script gives the same: $seen"
    eq "$1 RED" "$seen" "$2"
  }
  verdict_of() { grep -oE '^::error title=pr-stateless-plan::verdict=[a-z_]+' "$WORK/run-$1/log" | sed 's/.*=//'; }
  headline_of() { sed -n 5p "$(comment_of "$1")"; }
  end_of() { printf '%s:%s' "$(rc_of "$1")" "$(verdict_of "$1")"; }
  outcome_of() { printf '%s:%s' "$(rc_of "$1")" "$(headline_of "$1")"; }
  first_list() { sed -n '/^```text$/,/^```$/p' "$(comment_of "$1")" | head -n "$2"; }
  holds() { # <run> <file of the run> <text>
    if grep -qF -- "$3" "$WORK/run-$1/$2"; then echo yes; else echo no; fi
  }
  sees_key() { environment_of "$1" | tr ' ' '\n' | grep -cx 'AWS_ACCESS_KEY_ID'; }
  names_nested() { printf '%s:%s' "$(rc_of "$1")" "$(grep -c '^sentry$' "$(comment_of "$1")")"; }
  red "G1.3-error-text" "yes" holds temp/out/comment.md "$PLANTED"
  red "G2.1-head-twice" "No address was added or removed, and no compared attribute of a managed resource changed. The files below may still change a host." headline_of
  red "G2.2-no-backend-override" "init_failed" verdict_of
  red "G2.2-backend-path" "0:" end_of
  red "G2.3-second-state" "head_unplanned" verdict_of
  for m in text-before comment-end joined-files top-level-only no-files; do red "G2.3-$m" "head_unplanned" verdict_of; done
  red "G2.3-module-sentry" "init_failed" verdict_of
  red "G2.3-override-file" "0:" end_of
  red "G2.4-byte-order-mark" "0:" end_of
  red "G2.4-first-import-only" "import_not_stripped" verdict_of
  red "G2.5-open-environment" "1" sees_key
  red "G2.5-token-argv" "yes" holds argv "$LIVE"
  ONE="plan -refresh=false -lock=false -input=false -no-color -var-file="
  red "G2.6-own-fixture-only" "${ONE}base/$ROOT/tests/pr-plan-inert.tfvars"$'\n'"${ONE}head/$ROOT/tests/pr-plan-inert.tfvars" plan_inputs
  red "G2.6-base-fixture-only" "${ONE}base/$ROOT/tests/pr-plan-inert.tfvars"$'\n'"${ONE}base/$ROOT/tests/pr-plan-inert.tfvars" plan_inputs
  red "G2.7-base-plan-red" "1:Comparison not available: the base does not plan. The head's addresses are listed below." outcome_of
  red "G2.7-base-init-green" "0:Comparison not available: the base does not plan. The head's addresses are listed below." outcome_of
  red "G2.8-empty-green" "0" rc_of
  red "G2.9-no-changes" "No address was added or removed, and no compared attribute of a managed resource changed. " headline_of
  red "G2.11-skip-honoured" "0:The comparison did not finish. See the run log." outcome_of
  red "G2.12-fence-open" "open" fences_closed
  red "G2.13-nested-unnamed" "0:0" names_nested
  red "G2.14-code-unlisted" $'```text\nnamed.test.auto.tfvars\nnamed.test.tf.json\n```' first_list 4
  red "G2.14-json-unlisted" $'```text\nmain.tf\nmodules/test/main.tf\nnamed.test.auto.tfvars\nnamed.test.b.tf\n```' first_list 6
  for m in odd-import open-comment heredoc import-in-comment cut-write; do red "G2.15-$m" "0:" end_of; done
  for m in root-link parent-link submodule reserved-name; do red "G2.18-$m" "0:" end_of; done
  red "G2.14-inert-unlisted" "" first_list 2
  red "G2.3-workspace-sentry" "yes" holds show.json "$PLANTED"
  red "G2.3-unicode-escape" "0:" end_of
  red "G2.19-module-outside-dir" "0:" end_of
  red "G2.19-module-test-spoof" "0:" end_of
  red "G2.19-tftest-outside" "0:" end_of
  red "G2.19-modules-json-missing" "0:" end_of
  # "landed" says only that the edit applied. A mutant that no row reads shows nothing.
  ungraded() {
    local name
    for name in "${!MUTANT_DIR[@]}"; do [[ -n "${GRADED[$name]:-}" ]] || printf '%s ' "$name"; done
  }
  eq "every mutant is graded by a row" "$(ungraded)" ""
fi

echo
# Measured counts, moved up by hand when rows are added: the rows of both modes, then those of the full mode.
# FULL_RAN is re-bound here so the floor block stands alone (guard-vacuity-floor mutates only this block).
FULL_RAN="${FULL_RAN:-0}"
MIN_CASES=$((69 + 311 * FULL_RAN))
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
