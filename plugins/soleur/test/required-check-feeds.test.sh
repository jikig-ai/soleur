#!/usr/bin/env bash
# Suite for scripts/required-check-feeders.txt and plugins/soleur/scripts/required-check-feeds.sh.
#
# TABLE. The rows (check name, required name, will|may) must equal the rows derived from the workflows:
#   - an owner is a job named in scripts/required-checks.txt, in a workflow that runs on pull_request,
#     pull_request_target or merge_group;
#   - its feeders are the jobs it needs, directly or through another job. A `continue-on-error: true` job cannot
#     fail its dependents, so it is left out and not walked. A job that runs after a failed need (`always()` or
#     `!cancelled()`) must also read `needs.<job>.result`, else that need cannot fail it. An owner without such an
#     `if:` is refused, because GitHub counts a skipped required check as passed;
#   - a check name is the job's `name:`, or its id, without one trailing ` (...)` matrix suffix;
#   - `may` marks a name that more than one job of those workflows has.
# A job that influences a required check without `needs:` is out of scope.
# M1 to M11 change a copy of the table or of the workflows and run the same check.
#
# LOOKUP. Each row runs the script in a fixture repository and compares its whole output byte for byte.
export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
SUT="$REPO_ROOT/plugins/soleur/scripts/required-check-feeds.sh"
TABLE="$REPO_ROOT/scripts/required-check-feeders.txt"
REQUIRED="$REPO_ROOT/scripts/required-checks.txt"
WORKFLOWS="$REPO_ROOT/.github/workflows"
# shellcheck source=lib/git-fixture-env.sh disable=SC1091
source "$SCRIPT_DIR/lib/git-fixture-env.sh"

cases=0; passes=0; fails=0
pass() { passes=$((passes + 1)); printf '  [ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  [FAIL] %s\n' "$1" >&2; }

# Instrument self-check: both helpers must record before any row is trusted.
{ pass self-check; fail self-check; } >/dev/null 2>&1
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then
  printf '[FATAL] instrument self-check: pass/fail did not both record\n' >&2; exit 1
fi
passes=0; fails=0

if ! python3 -I -c 'import yaml' >/dev/null 2>&1; then
  printf '[FATAL] this suite needs python3 with PyYAML\n' >&2; exit 1
fi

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
SANDBOX="$(mktemp -d "$TMPDIR/required-check-feeds.XXXXXXXX")" || { printf '[FATAL] mktemp failed\n' >&2; exit 1; }
assert_fixture_dir "$SANDBOX"
trap 'rm -rf "$SANDBOX"' EXIT
git_fixture_env "$SANDBOX" || exit 1

# --- the table ------------------------------------------------------------------------------------
DERIVE="$SANDBOX/derive.py"
cat > "$DERIVE" <<'PY'
import glob
import os
import sys

import yaml

LOADER = getattr(yaml, "CSafeLoader", yaml.SafeLoader)
PR_EVENTS = {"pull_request", "pull_request_target", "merge_group"}


def events(workflow):
    on = workflow.get(True, workflow.get("on"))  # YAML 1.1 reads the bare key `on` as true
    return {on} if isinstance(on, str) else set(on or [])


def raw_name(job_id, job):
    return str(job.get("name") or job_id)


def base_name(job_id, job):
    name = raw_name(job_id, job)
    return name[: name.rindex(" (")] if name.endswith(")") and " (" in name else name


def check_name(job_id, job):
    name = base_name(job_id, job)
    if "${{" in name or "\t" in name or "\n" in name or "uses" in job:
        sys.exit(f"feeder job {job_id!r}: its check name cannot be written as a table row")
    return name


def runs_after_a_failure(job):
    return any(call in str(job.get("if") or "") for call in ("always()", "!cancelled()", "! cancelled()"))


def reads_result(job, need):
    body = yaml.safe_dump({key: value for key, value in job.items() if key != "needs"}, width=10**6)
    return any(text in body for text in (f"needs.{need}.result", "needs.*.result", "toJSON(needs)", "toJson(needs)"))


def tolerated(job_id, job):
    value = job.get("continue-on-error", False)
    if not isinstance(value, bool):
        sys.exit(f"job {job_id!r}: continue-on-error is an expression, so this check cannot say whether its failure counts")
    return value


def feeders(jobs, job_id, seen):
    needs = jobs[job_id].get("needs") or []
    for need in [needs] if isinstance(needs, str) else needs:
        if need not in jobs:
            sys.exit(f"job {job_id!r} needs {need!r}, which is not a job of its workflow")
        # A job that runs after a failed need fails only when it reads the result. Any other job is skipped.
        if runs_after_a_failure(jobs[job_id]) and not reads_result(jobs[job_id], need):
            continue
        if need not in seen and not tolerated(need, jobs[need]):
            seen.add(need)
            feeders(jobs, need, seen)
    return seen


directory, required_file = sys.argv[1:]
with open(required_file, encoding="utf-8") as handle:
    lines = [line.strip() for line in handle]
required = [line for line in lines if line and not line.startswith("#")]
if not required:
    sys.exit("no required check name was read")

workflows = []
for path in sorted(glob.glob(os.path.join(directory, "*.y*ml"))):
    with open(path, encoding="utf-8") as handle:
        workflow = yaml.load(handle, Loader=LOADER)
    if events(workflow) & PR_EVENTS:
        workflows.append(workflow.get("jobs") or {})

found, pairs = set(), set()
for jobs in workflows:
    for job_id, job in jobs.items():
        name = raw_name(job_id, job)
        if name in required:
            found.add(name)
            if job.get("needs") and not runs_after_a_failure(job):
                sys.exit(f"required job {job_id!r} is skipped when a job it needs fails, and GitHub counts a skipped check as passed")
            pairs |= {(check_name(f, jobs[f]), name) for f in feeders(jobs, job_id, set())}

missing = [name for name in required if name not in found]
if missing:
    sys.exit("\n".join(f"required check {name!r} is not a job of any PR or queue workflow" for name in missing))
if not pairs:
    sys.exit("no feeder was found")


def occurrences(name):
    return sum(name == base_name(job_id, job) for jobs in workflows for job_id, job in jobs.items())


rows = [f"{name}\t{owner}\t{'may' if occurrences(name) > 1 else 'will'}" for name, owner in pairs]
print("\n".join(sorted(rows, key=str.encode)))
PY

rows_of() { awk '!/^#/ && !/^[[:space:]]*$/' "$1"; }

check_table() { # <workflow dir> <required names file> <table> — 0 when equal, else 1 with the reason and the derived rows
  local derived listed
  if ! derived="$(python3 -I "$DERIVE" "$1" "$2" 2>&1)"; then
    printf 'cannot derive the table: %s\n' "$derived"
    return 1
  fi
  listed="$(rows_of "$3")"
  if [[ "$listed" == "$derived" ]]; then return 0; fi
  printf 'rows that differ (< in the table, > from the workflows):\n'
  diff <(printf '%s\n' "$listed") <(printf '%s\n' "$derived")
  printf 'derived table:\n%s\n' "$derived"
  return 1
}

green() { # <label> <workflow dir> <required names file> <table>
  local out
  cases=$((cases + 1))
  if out="$(check_table "$2" "$3" "$4")"; then pass "$1"; else fail "$1"; printf '%s\n' "$out" >&2; fi
}
red() { # <label> <text the reason must contain> <workflow dir> <table>
  local out
  cases=$((cases + 1))
  if out="$(check_table "$3" "$REQUIRED" "$4")"; then fail "$1: the check stayed green"
  elif [[ "$out" == *"$2"* ]]; then pass "$1"
  else fail "$1: red for another reason: $out"; fi
}

MUTATE="$SANDBOX/mutate.py"
cat > "$MUTATE" <<'PY'
import glob
import os
import sys

import yaml

LOADER = getattr(yaml, "CSafeLoader", yaml.SafeLoader)
directory, mutation = sys.argv[1:]
changed = 0
for path in glob.glob(os.path.join(directory, "*.y*ml")):
    with open(path, encoding="utf-8") as handle:
        workflow = yaml.load(handle, Loader=LOADER)
    jobs = workflow.get("jobs") or {}
    before = changed
    if mutation in ("direct", "indirect") and "test" in jobs:
        dependent = jobs["test"] if mutation == "direct" else jobs["test-scripts"]
        needs = dependent.get("needs") or []
        dependent["needs"] = ([needs] if isinstance(needs, str) else list(needs)) + ["added-job"]
        dependent["env"] = {**(dependent.get("env") or {}), "ADDED": "${{ needs.added-job.result }}"}
        jobs["added-job"] = {"runs-on": "ubuntu-latest", "steps": [{"run": "true"}]}
        changed += 1
    if mutation == "tolerated" and {"test", "test-bun"} <= set(jobs):
        jobs["test-bun"]["continue-on-error"] = True
        changed += 1
    if mutation == "unread" and {"test", "test-bun"} <= set(jobs):
        text = yaml.safe_dump(jobs["test"], width=10**6)
        jobs["test"] = yaml.load(text.replace("needs.test-bun.result", "needs.test-webplat.result"), Loader=LOADER)
        changed += 1
    if mutation == "skipped" and {"test", "test-bun"} <= set(jobs):
        jobs["test"]["if"] = str(jobs["test"]["if"]).replace("always() && ", "")
        changed += 1
    if mutation == "rename" and "e2e" in jobs:
        jobs["e2e"]["name"] = "e2e-renamed"
        changed += 1
    if mutation == "string-needs":
        for job in jobs.values():
            if isinstance(job.get("needs"), list) and len(job["needs"]) == 1:
                job["needs"] = job["needs"][0]
                changed += 1
    if changed > before:
        with open(path, "w", encoding="utf-8") as handle:
            yaml.safe_dump(workflow, handle)
if not changed:
    sys.exit(f"mutation {mutation} changed nothing")
PY
mutant() { # <mutation> — sets WF to a changed copy of the workflows
  WF="$SANDBOX/wf-$1"
  assert_fixture_dir "$WF"
  if ! cp -R "$WORKFLOWS" "$WF" || ! python3 -I "$MUTATE" "$WF" "$1"; then
    printf '[FATAL] mutation %s was not applied\n' "$1" >&2; exit 1
  fi
}
edited_table() { # <name> — sets TB to the table rows read from stdin; they must differ from the real ones
  TB="$SANDBOX/table-$1"
  assert_fixture_dir "$TB"
  LC_ALL=C sort > "$TB"
  if [[ "$(cat "$TB")" == "$(rows_of "$TABLE")" ]]; then
    printf '[FATAL] table edit %s changed nothing\n' "$1" >&2; exit 1
  fi
}

for f in "$SUT" "$TABLE" "$REQUIRED"; do
  [[ -f "$f" ]] || { printf '[FATAL] missing: %s\n' "$f" >&2; exit 1; }
done

echo "== the table equals the workflows"
green "scripts/required-check-feeders.txt matches .github/workflows" "$WORKFLOWS" "$REQUIRED" "$TABLE"

FIRST="$(rows_of "$TABLE" | head -n 1)"
edited_table M1 < <(rows_of "$TABLE" | tail -n +2)
red "M1 a deleted row" "> $FIRST" "$WORKFLOWS" "$TB"
edited_table M2 < <(rows_of "$TABLE"; printf 'nobody-needs-this\ttest\twill\n')
red "M2 a row for a job that no required check needs" $'< nobody-needs-this\ttest\twill' "$WORKFLOWS" "$TB"
mutant direct
red "M3 a job added to the needs of test" $'> added-job\ttest\twill' "$WF" "$TABLE"
mutant indirect
red "M4 an indirect dependency added" $'> added-job\ttest\twill' "$WF" "$TABLE"
mutant tolerated
red "M5 test-bun with continue-on-error" $'< test-bun\ttest\twill' "$WF" "$TABLE"
mutant unread
red "M10 test no longer reads the result of test-bun" $'< test-bun\ttest\twill' "$WF" "$TABLE"
mutant skipped
red "M11 test is skipped when a job it needs fails" "required job 'test' is skipped" "$WF" "$TABLE"
edited_table M6 < <(rows_of "$TABLE" | awk 'BEGIN { FS = OFS = "\t" } $1 == "detect-changes" { $3 = "will" } { print }')
red "M6 detect-changes written as will" $'> detect-changes\ttenant-integration-required\tmay' "$WORKFLOWS" "$TB"
mutant rename
red "M7 a required job renamed in every workflow" "required check 'e2e' is not a job" "$WF" "$TABLE"
mkdir "$SANDBOX/wf-none"
red "M8 no workflow file" "required check 'test' is not a job" "$SANDBOX/wf-none" "$TABLE"
mutant string-needs
green "M9 needs written as a string" "$WF" "$REQUIRED" "$TABLE"

# A small workflow set in which each derivation rule decides at least one row.
SMALL="$SANDBOX/small"
mkdir "$SMALL"
cat > "$SMALL/a.yml" <<'YML'
on: pull_request
jobs:
  gate: {name: Gate, if: always(), needs: [middle, helper, twin], env: {A: "${{ needs.middle.result }} ${{ needs.twin.result }}"}}
  helper: {}
  twin: {name: Twin}
  other-twin: {name: Twin}
  middle: {name: "Middle (${{ matrix.part }})", needs: [leaf, shared, tolerant]}
  leaf: {}
  shared: {}
  tolerant: {continue-on-error: true, needs: [behind-tolerant]}
  behind-tolerant: {}
  bystander: {}
YML
cat > "$SMALL/b.yml" <<'YML'
"on": [push, merge_group]
jobs:
  other: {name: shared}
YML
cat > "$SMALL/c.yml" <<'YML'
on: {schedule: [{cron: "0 0 * * *"}]}
jobs:
  leaf: {}
  gate: {name: Gate, if: always(), needs: nightly, env: {A: "${{ needs.nightly.result }}"}}
  nightly: {}
YML
printf '# names\n\nGate\n' > "$SANDBOX/small-required"
printf '# rows\nMiddle\tGate\twill\nTwin\tGate\tmay\nleaf\tGate\twill\nshared\tGate\tmay\n' > "$SANDBOX/small-table"
green "each derivation rule on a small workflow set" "$SMALL" "$SANDBOX/small-required" "$SANDBOX/small-table"
cp -R "$SMALL" "$SANDBOX/small-expr"
sed -i 's/continue-on-error: true/continue-on-error: "${{ true }}"/' "$SANDBOX/small-expr/a.yml"
sed -i 's/^Gate$/test/' "$SANDBOX/small-required"
sed -i 's/name: Gate/name: test/' "$SANDBOX/small-expr/a.yml"
cases=$((cases + 1))
if expr_out="$(check_table "$SANDBOX/small-expr" "$SANDBOX/small-required" "$SANDBOX/small-table")"; then fail "continue-on-error as an expression: the check stayed green"
elif [[ "$expr_out" == *"continue-on-error is an expression"* ]]; then pass "continue-on-error as an expression is refused"
else fail "continue-on-error as an expression: red for another reason: $expr_out"; fi

# --- the lookup -----------------------------------------------------------------------------------
NOT_LISTED=""  # no row: the callers print their own sentence
RERUN="rerun the failed job once its workflow run has ended only if the cause is known, random and not red on main."
repo() { # <name> [table] — sets R to a fixture repository, with the table when one is given
  R="$SANDBOX/repo-$1"
  assert_fixture_dir "$R"
  mkdir -p "$R/scripts"
  git -C "$R" init -q || { printf '[FATAL] git init failed\n' >&2; exit 1; }
  if [[ -n "${2:-}" ]]; then cp "$2" "$R/scripts/required-check-feeders.txt"; fi
}
SET=(env)  # the environment of the next lookups
answer() { # <label> <the whole expected line> <directory> [argument...]
  local label="$1" want="$2" dir="$3" rc=0
  shift 3
  cases=$((cases + 1))
  (cd "$dir" && "${SET[@]}" bash "$SUT" "$@") > "$SANDBOX/out" 2> "$SANDBOX/err" < /dev/null || rc=$?
  if [[ "$rc" -eq 0 && ! -s "$SANDBOX/err" ]] && printf '%s' "${want:+$want$'\n'}" | cmp -s - "$SANDBOX/out"; then
    pass "$label"
  else
    fail "$label: rc=$rc, want [$want], got [$(cat "$SANDBOX/out")], stderr [$(cat "$SANDBOX/err")]"
  fi
}

echo "== the lookup with the real table"
repo real "$TABLE"; REAL="$R"
answer "FD1 a matrix leg of test-scripts" "required check 'test' will fail when it reports; $RERUN" \
  "$REAL" 'test-scripts (3/12)' test e2e
answer "FD2 detect-changes" "required check 'tenant-integration-required' may fail when it reports; $RERUN" \
  "$REAL" detect-changes test tenant-integration-required
answer "FD3 a name outside the table" "$NOT_LISTED" "$REAL" lint test
answer "FD4 the fed check is not required here" "$NOT_LISTED" "$REAL" test-scripts e2e
answer "from a subdirectory" "required check 'test' will fail when it reports; $RERUN" "$REAL/scripts" test-bun test

echo "== the lookup without a usable table"
repo bare
answer "FD3 no data file" "$NOT_LISTED" "$R" test-scripts test
mkdir "$R/scripts/required-check-feeders.txt"
answer "the data file is a directory" "$NOT_LISTED" "$R" test-scripts test
mkdir -p "$SANDBOX/no-git/scripts"
cp "$TABLE" "$SANDBOX/no-git/scripts/"
answer "FD3 not a git tree" "$NOT_LISTED" "$SANDBOX/no-git" test-scripts test

echo "== the lookup with a crafted table"
# shellcheck disable=SC2016  # the command substitution must stay text
HOSTILE='evil$(touch PWN)'"'"'"`;'$'\e''[31mé!'
LONG="$(printf 'x%.0s' {1..150})"
{
  printf '# note\tgate one\twill\n\n'
  printf 'a.b\tgate one\twill\n'
  printf 'alpha\tgate one\twill\nalpha\tgate two\tmay\n'
  printf 'two-fields\tgate one\nbad-verb\tgate one\tmust\nupper-verb\tgate one\tWILL\nfour-fields\tgate one\twill\tmore\nwill\n'
  printf '\tgate one\twill\ncrlf\tgate one\twill\r\n'
  printf 'hostile\t%s\twill\nlong\t%s\twill\n' "$HOSTILE" "$LONG"
  printf 'last\tgate one\twill'
} > "$SANDBOX/crafted"
repo crafted "$SANDBOX/crafted"; CRAFTED="$R"
ONE="required check 'gate one' will fail when it reports"
answer "two required checks fed by one name" \
  "$ONE; required check 'gate two' may fail when it reports; $RERUN" "$CRAFTED" alpha 'gate two' 'gate one'
answer "only the passed one of two is named" "required check 'gate two' may fail when it reports; $RERUN" "$CRAFTED" alpha 'gate two'
answer "a required name passed twice is named once" "$ONE; $RERUN" "$CRAFTED" alpha 'gate one' 'gate one'
answer "only one matrix suffix is removed" "$NOT_LISTED" "$CRAFTED" 'alpha (1) (2)' 'gate one'
answer "a suffix without the space stays" "$NOT_LISTED" "$CRAFTED" 'alpha(1)' 'gate one'
answer "a name with a dot matches itself" "$ONE; $RERUN" "$CRAFTED" a.b 'gate one'
answer "a dot is not a wildcard" "$NOT_LISTED" "$CRAFTED" aXb 'gate one'
answer "a star is not a wildcard" "$NOT_LISTED" "$CRAFTED" 'alph*' 'gate one'
answer "a prefix does not match" "$NOT_LISTED" "$CRAFTED" alph 'gate one'
answer "a comment is not a row" "$NOT_LISTED" "$CRAFTED" '# note' 'gate one'
for name in two-fields bad-verb four-fields crlf; do
  answer "an unreadable row: $name" "$NOT_LISTED" "$CRAFTED" "$name" 'gate one' will
done
answer "an unreadable row: one field" "$NOT_LISTED" "$CRAFTED" will will
answer "an empty failing name" "$NOT_LISTED" "$CRAFTED" '' 'gate one'
answer "a last row without a newline" "$ONE; $RERUN" "$CRAFTED" last 'gate one'
answer "a hostile required name is cleaned" \
  "required check 'evil(touch PWN)31m' will fail when it reports; $RERUN" "$CRAFTED" hostile "$HOSTILE"
answer "a hostile name that was not passed is not printed" "$NOT_LISTED" "$CRAFTED" hostile 'gate one'
answer "a long required name is cut to 100" "required check '${LONG:0:100}' will fail when it reports; $RERUN" "$CRAFTED" long "$LONG"
answer "a hostile failing name is not printed" "$NOT_LISTED" "$CRAFTED" "$HOSTILE"$'\n'"alpha" 'gate one'
answer "no required name" "$NOT_LISTED" "$CRAFTED" alpha
answer "no argument" "$NOT_LISTED" "$CRAFTED"

echo "== the lookup under a caller's environment"
SET=(env SHELLOPTS=errexit:nounset:pipefail BASHOPTS=nocasematch IFS=a CDPATH=/ GIT_DIR=/nonexistent GIT_WORK_TREE=/nonexistent)
answer "strict options and git variables: a match" "$ONE; $RERUN" "$CRAFTED" alpha 'gate one'
answer "strict options and git variables: another case of the name" "$NOT_LISTED" "$CRAFTED" ALPHA 'gate one'
answer "strict options and git variables: another case of the verb" "$NOT_LISTED" "$CRAFTED" upper-verb 'gate one'
answer "strict options and git variables: not a git tree" "$NOT_LISTED" "$SANDBOX/no-git" test-scripts test
answer "strict options and git variables: no argument" "$NOT_LISTED" "$CRAFTED"
SET=(env)

# The callers' mocks have an arm for exactly this argv.
export GIT_ARGV="$SANDBOX/git-argv" GIT_TOP="$CRAFTED"
# shellcheck disable=SC2329  # called by the script through the exported function
git() { printf '%s\n' "$*" >> "$GIT_ARGV"; printf '%s\n' "$GIT_TOP"; }
export -f git
answer "the root comes from the caller's git" "$ONE; $RERUN" "$SANDBOX/no-git" alpha 'gate one'
unset -f git
cases=$((cases + 1))
if [[ "$(cat "$GIT_ARGV")" == "rev-parse --show-toplevel" ]]; then pass "one git call, with that argv"
else fail "git was called as: $(cat "$GIT_ARGV")"; fi

echo "== $passes passed, $fails failed, $cases rows"
# Both checks exit directly: they must hold when fail() records nothing.
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf '[FATAL] %d verdicts for %d rows\n' "$((passes + fails))" "$cases" >&2
  exit 1
fi
MIN_CASES=52  # every row: raise it with each new one
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] only %d rows ran (floor %d)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
[[ "$fails" -eq 0 ]] || exit 1
