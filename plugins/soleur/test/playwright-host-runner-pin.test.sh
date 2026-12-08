#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Guard (#13706) — no workflow job installs Playwright browsers on a runner OS
# the lockfile's Playwright cannot serve.
#
# WHAT THIS EXISTS TO CATCH. The post-deploy `live-verify` job in
# web-platform-release.yml ran `npx playwright install --with-deps chromium` on
# the floating `ubuntu-latest` label. GitHub moved that label to ubuntu-26.04,
# Playwright 1.58.2 (the lockfile pin) ships no chromium build for it, the
# install failed, the harness was skipped, and every triggering release went red
# with `CANT-RUN:no-result-line` having verified nothing (run 47928496359).
#
# PROPERTY. A job with no `container:` whose `run:` text installs Playwright
# browsers must run on a member of the closed allowlist below, written either as
# a string or as a one-element list. Anything else is RED: a floating label, a
# literal pin outside the list, a `${{ }}` expression, a mapping, a multi-label
# list. The allowlist is valid only for the Playwright version it was written
# for, so the suite also fails when the lockfile's `@playwright/test` moves off
# PINNED, and when the ci.yml `e2e` job's container tag stops matching the
# lockfile (that job only: two other jobs deliberately run newer images).
#
# ASSEMBLY. Every tracked `*.yml`/`*.yaml` directly under the repo-root
# `.github/workflows/` (the only directory GitHub executes; a reusable workflow
# is itself a file in that set). Each step's `run:` text is normalised by
# dropping shell comment lines, then joining backslash-continued lines. Two
# census inputs cover indirection the per-job scan cannot resolve: every tracked
# `package.json` `scripts` entry, and every non-comment line under
# `.github/actions/` and `scripts/`. A hit in either is RED with a message to
# extend this guard.
#
# BUMP CHECKLIST (printed on a lockfile or container mismatch): the lockfile,
# the ci.yml `e2e` container tag AND digest, the live-verify `runs-on` pin and
# its comment, ALLOW and PINNED below, the pinned label in
# scripts/followthroughs/live-verify-runner-pin-13706.sh, and the ADR-064
# amendment. The anchor is that ALLOW and PINNED are literals here: widening the
# allowlist or moving the tripwire is an edit to this file, reviewed beside the
# lockfile change that justifies it.
#
# MODES. `bash <this> [ROOT]` runs the real-tree check (ROOT defaults to the
# repo root) and the mutation battery below. `PWPIN_SCAN_ONLY=1 bash <this> ROOT`
# runs only the analyser on ROOT and exits 0 (clean) or 1 (a finding or the
# host-job floor); `PWPIN_LIST=1` adds one `SCANNED<TAB><path>` line per file
# read, which the battery uses to prove a mutated path was in scope.
#
# RED BY DESIGN AT THE COMMIT THAT INTRODUCES IT (cq-write-failing-tests-before):
# that commit's live-verify job still floats on ubuntu-latest.
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF="$HERE/$(basename "${BASH_SOURCE[0]}")"
REPO_ROOT="$(cd "$HERE/../../.." && pwd)"

# The analyser. Prints tab-separated records, one per finding:
#   SCANNED <path>                         (PWPIN_LIST=1 only)
#   HOSTJOB OK|BAD <file> <job> <runs-on as JSON>
#   LOCKFILE OK|BAD <version>
#   E2E OK|BAD <container tag version>
#   PKGSCRIPT BAD <file> <script key>
#   CENSUS BAD <file> <line>
#   ERROR <what> <detail>
analyse() { # analyse <root> <list 0|1>
  python3 - "$1" "$2" <<'PY'
import json, os, re, subprocess, sys

import yaml

root, listing = sys.argv[1], sys.argv[2] == "1"
ALLOW = {"ubuntu-22.04", "ubuntu-24.04"}
PINNED = "1.58.2"
INSTALL = re.compile(r"playwright(@\S+)?\s+install")
COMMENT = re.compile(r"^[ \t]*#")
LOCK = "apps/web-platform/package-lock.json"
CI = ".github/workflows/ci.yml"

# The C loader when present: the pure-Python one takes ~8 s over the workflow tree, and
# the battery runs this analyser two dozen times. Both build the same safe document.
Loader = getattr(yaml, "CSafeLoader", yaml.SafeLoader)

env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
env["GIT_CONFIG_NOSYSTEM"] = "1"
env["GIT_CONFIG_GLOBAL"] = os.devnull


def out(*fields):
    print("\t".join(str(f) for f in fields))


def git(*args):
    p = subprocess.run(["git", "-C", root, *args], env=env, capture_output=True, text=True)
    return p.returncode, p.stdout


def norm(text):
    kept = [ln for ln in text.split("\n") if not COMMENT.match(ln)]
    return re.sub(r"\\\n", " ", "\n".join(kept))


rc, listed = git("ls-files", "-z")
if rc != 0:
    out("ERROR", "ls-files", rc)
    sys.exit(0)
files = [f for f in listed.split("\0") if f]
workflows = [f for f in files if re.fullmatch(r"\.github/workflows/[^/]+\.ya?ml", f)]
census = [f for f in files if f.startswith(".github/actions/") or f.startswith("scripts/")]
pkgs = [f for f in files if f == "package.json" or f.endswith("/package.json")]
if listing:
    for f in workflows + census + pkgs + [LOCK]:
        out("SCANNED", f)

for f in workflows:
    try:
        with open(os.path.join(root, f), encoding="utf-8") as fh:
            doc = yaml.load(fh, Loader=Loader)
    except Exception as e:  # noqa: BLE001 - any unreadable workflow is a finding
        out("ERROR", "parse", f, type(e).__name__)
        continue
    jobs = (doc or {}).get("jobs") if isinstance(doc, dict) else None
    if not isinstance(jobs, dict):
        continue
    for job_name, job in jobs.items():  # per-job-check
        if not isinstance(job, dict) or job.get("container"):
            continue
        text = "\n".join(
            norm(s["run"])
            for s in (job.get("steps") or [])
            if isinstance(s, dict) and isinstance(s.get("run"), str)
        )
        if not INSTALL.search(text):
            continue
        ro = job.get("runs-on")
        ok = (isinstance(ro, str) and ro in ALLOW) or (
            isinstance(ro, list) and len(ro) == 1 and isinstance(ro[0], str) and ro[0] in ALLOW
        )
        out("HOSTJOB", "OK" if ok else "BAD", f, job_name, json.dumps(ro))

try:
    with open(os.path.join(root, LOCK), encoding="utf-8") as fh:
        ver = json.load(fh)["packages"]["node_modules/@playwright/test"]["version"]
except Exception:  # noqa: BLE001
    ver = None
out("LOCKFILE", "OK" if ver == PINNED else "BAD", ver)

tag = None
try:
    with open(os.path.join(root, CI), encoding="utf-8") as fh:
        c = yaml.load(fh, Loader=Loader)["jobs"]["e2e"]["container"]
    img = c.get("image") if isinstance(c, dict) else c
    m = re.match(r"mcr\.microsoft\.com/playwright:v([^-@]+)-", img or "")
    tag = m.group(1) if m else None
except Exception:  # noqa: BLE001
    tag = None
out("E2E", "OK" if tag is not None and tag == ver else "BAD", tag)

for f in pkgs:
    try:
        with open(os.path.join(root, f), encoding="utf-8") as fh:
            scripts = json.load(fh).get("scripts") or {}
    except Exception as e:  # noqa: BLE001
        out("ERROR", "parse", f, type(e).__name__)
        continue
    for key, val in scripts.items():
        if isinstance(val, str) and INSTALL.search(val):
            out("PKGSCRIPT", "BAD", f, key)

p = subprocess.run(
    ["git", "-C", root, "grep", "-nE", r"playwright(@[^ ]+)?[[:space:]]+install", "--", ".github/actions", "scripts"],
    env=env, capture_output=True, text=True,
)
if p.returncode not in (0, 1):
    out("ERROR", "census-grep", p.returncode)
for line in p.stdout.splitlines():
    path, lineno, content = line.split(":", 2)
    if COMMENT.match(content):
        continue
    out("CENSUS", "BAD", path, lineno)
PY
}

# ── Scan-only mode ───────────────────────────────────────────────────────────
if [[ "${PWPIN_SCAN_ONLY:-}" == 1 ]]; then
  root="${1:-$REPO_ROOT}"
  records="$(analyse "$root" "${PWPIN_LIST:-0}")" || {
    printf 'FATAL: the analyser crashed on %s\n' "$root"; exit 2; }
  bad=0
  bump=0
  hostjobs=0
  while IFS=$'\t' read -r kind verdict rest; do
    case "$kind" in
      SCANNED) printf 'SCANNED\t%s\n' "$verdict" ;;
      HOSTJOB)
        hostjobs=$((hostjobs + 1))
        if [[ "$verdict" != OK ]]; then
          bad=$((bad + 1))
          printf 'BAD HOSTJOB: a job installs Playwright browsers on a runner outside {ubuntu-22.04, ubuntu-24.04}: %s\n' "$rest"
        fi
        ;;
      LOCKFILE|E2E)
        if [[ "$verdict" != OK ]]; then
          bad=$((bad + 1)); bump=1
          printf 'BAD %s: %s (lockfile @playwright/test must be the version the allowlist was written for, and the ci.yml e2e container tag must match it)\n' "$kind" "$rest"
        fi
        ;;
      PKGSCRIPT|CENSUS)
        bad=$((bad + 1))
        printf 'BAD %s: a Playwright browser install outside a workflow step (%s); this guard cannot resolve that indirection, so extend it before adding one\n' "$kind" "$rest"
        ;;
      *)
        bad=$((bad + 1))
        printf 'BAD %s: %s %s\n' "$kind" "$verdict" "$rest"
        ;;
    esac
  done <<<"$records"
  if (( bump == 1 )); then
    printf 'BUMP CHECKLIST: lockfile; ci.yml e2e container tag AND digest; live-verify runs-on pin and its comment; ALLOW and PINNED in %s; the pinned label in scripts/followthroughs/live-verify-runner-pin-13706.sh; the ADR-064 amendment.\n' "plugins/soleur/test/playwright-host-runner-pin.test.sh"
  fi
  MIN_HOSTJOBS=1
  if [[ "$hostjobs" -lt "$MIN_HOSTJOBS" ]]; then
    printf 'FLOOR: found %s host-installing job(s), expected at least 1; the scan saw nothing, which is not a pass (anti-vacuity floor)\n' "$hostjobs"
    exit 1
  fi
  if (( bad > 0 )); then
    printf 'RED: %s finding(s) over %s host-installing job(s)\n' "$bad" "$hostjobs"
    exit 1
  fi
  printf 'GREEN: %s host-installing job(s), all on allowlisted runners\n' "$hostjobs"
  exit 0
fi

# ── Battery mode ─────────────────────────────────────────────────────────────
# shellcheck source=plugins/soleur/test/lib/git-fixture-env.sh
source "$HERE/lib/git-fixture-env.sh"
python3 -c 'import yaml' 2>/dev/null || { printf 'FATAL: PyYAML is required\n'; exit 2; }

ROOT="${1:-$REPO_ROOT}"
passes=0
fails=0
cases=0
FAILURES=()
pass() { passes=$((passes + 1)); printf '[ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); FAILURES+=("$1"); printf '[FAIL] %s\n' "$1"; }
check() { # check <description> <command...>: one case, counted at the call site
  cases=$((cases + 1))
  if "${@:2}"; then pass "$1"; else fail "$1"; fi
}

# Instrument self-test: both helpers must move their counters before any verdict is trusted.
check "instrument self-test: pass() moves its counter" true
( check "instrument self-test: fail() moves its counter" false >/dev/null; [[ "$fails" -eq 1 && "$cases" -eq 2 ]] ) || {
  printf 'FATAL: fail() or check() is inert; no verdict below could be trusted\n'; exit 2; }
[[ "$passes" -eq 1 && "$cases" -eq 1 ]] || { printf 'FATAL: pass() or check() is inert\n'; exit 2; }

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

echo "=== Real tree: $ROOT ==="
real_out="$(PWPIN_SCAN_ONLY=1 bash "$SELF" "$ROOT" 2>&1)"
real_rc=$?
check "real tree: every host Playwright install is on an allowlisted runner (rc=$real_rc)" test "$real_rc" = 0
[[ "$real_rc" == 0 ]] || printf '%s\n' "$real_out" | head -n 20

SANDBOX="$(mktemp -d "$TMPDIR/pwpin.XXXXXXXX")" || { printf 'FATAL: mktemp failed\n'; exit 2; }
assert_fixture_dir "$SANDBOX"
trap 'rm -rf -- "$SANDBOX"' EXIT

# job_edit <dir> <workflow> <job> <python re> <replacement>: rewrite, inside ONE job's
# block, every line matching the pattern (re.sub on the line). Python rather than
# awk + mv so the write stays inside an interpreter the fixture ratchets do not read
# as a shell write through an unproven operand.
job_edit() {
  assert_fixture_dir "$1"
  python3 - "$1/$2" "$3" "$4" "$5" <<'PY'
import re, sys
path, job, pat, repl = sys.argv[1:5]
with open(path, encoding="utf-8") as fh:
    lines = fh.read().split("\n")
inside, hits = False, 0
for i, ln in enumerate(lines):
    if re.fullmatch(r"  %s:\s*" % re.escape(job), ln):
        inside = True
        continue
    if inside and re.match(r"  [^ #]", ln):
        inside = False
    if inside and re.search(pat, ln):
        lines[i] = re.sub(pat, lambda m: repl, ln)
        hits += 1
if hits == 0:
    sys.exit("job_edit: no line in job %s matched %r" % (job, pat))
with open(path, "w", encoding="utf-8") as fh:
    fh.write("\n".join(lines))
PY
}

# set_runs_on <dir> <value>: rewrite the live-verify job's runs-on line only.
set_runs_on() {
  job_edit "$1" .github/workflows/web-platform-release.yml live-verify '^    runs-on:.*$' "    runs-on: $2"
}

# write_file <dir> <relative path> <content>
write_file() {
  assert_fixture_dir "$1"
  mkdir -p -- "$(dirname "$1/$2")" && printf '%s\n' "$3" >"$1/$2"
}

# tree_of <dir>: stage everything and print the staged tree id.
tree_of() {
  assert_fixture_dir "$1"
  ( git_fixture_env "$1" && cd "$1" && git add -A && git write-tree )
}

# Base fixture: the tracked guard inputs at HEAD, with live-verify normalised to a
# compliant pin so every row below differs from a GREEN control by one edit. Of
# `scripts/` it carries only the file holding today's one census hit (a comment the
# filter must drop); the real-tree check above already scans all of `scripts/`, and
# a full copy per row cost ~19 MB and several seconds.
BASE="$SANDBOX/base"
assert_fixture_dir "$BASE"
mkdir -p -- "$BASE" || { printf 'FATAL: mkdir failed\n'; exit 2; }
mapfile -t PKG_JSONS < <(git -C "$REPO_ROOT" ls-files | grep -E '(^|/)package\.json$')
ARCHIVE_PATHS=(.github/workflows .github/actions scripts/watch-live-verify-pass.sh
  apps/web-platform/package-lock.json "${PKG_JSONS[@]}")
git -C "$REPO_ROOT" archive HEAD -- "${ARCHIVE_PATHS[@]}" | tar -x -C "$BASE"
archive_rc=("${PIPESTATUS[@]}")
[[ "${archive_rc[0]}" == 0 && "${archive_rc[1]}" == 0 ]] || {
  printf 'FATAL: git archive | tar failed (%s)\n' "${archive_rc[*]}"; exit 2; }
set_runs_on "$BASE" ubuntu-24.04 || { printf 'FATAL: could not normalise the base fixture\n'; exit 2; }
( git_fixture_env "$BASE" && cd "$BASE" && git init -q && git add -A ) || {
  printf 'FATAL: could not initialise the base fixture repository\n'; exit 2; }

# row <id> <GREEN|RED> <reason regex> <path that must be scanned> <mutator> [args...]
# The mutator receives the row's fixture as its FIRST argument.
row() {
  local id="$1" want="$2" reason="$3" path="$4" fx before after out rc
  shift 4
  fx="$SANDBOX/$id"
  assert_fixture_dir "$fx"
  cp -a -- "$BASE" "$fx" || { printf 'FATAL: could not copy the base fixture for %s\n' "$id"; exit 2; }
  before="$(tree_of "$fx")" || { printf 'FATAL: could not stage %s\n' "$id"; exit 2; }
  "$1" "$fx" "${@:2}" || { printf 'FATAL: mutator for %s failed\n' "$id"; exit 2; }
  after="$(tree_of "$fx")" || { printf 'FATAL: could not stage %s\n' "$id"; exit 2; }
  if [[ "$1" == noop ]]; then
    check "$id: the control fixture is unchanged" test "$before" = "$after"
  else
    check "$id: the mutation landed (staged tree changed)" test "$before" != "$after"
  fi
  out="$(PWPIN_SCAN_ONLY=1 PWPIN_LIST=1 bash "$SELF" "$fx" 2>&1)"
  rc=$?
  check "$id: $path is in the scanned set" grep -qxF "SCANNED	$path" <<<"$out"
  if [[ "$want" == GREEN ]]; then
    check "$id: verdict GREEN (rc=$rc)" test "$rc" = 0
  else
    check "$id: verdict RED (rc=$rc)" test "$rc" = 1
    check "$id: RED for the named reason /$reason/" grep -qE "$reason" <<<"$out"
  fi
  if [[ "$want" == GREEN && "$rc" != 0 ]] || [[ "$want" == RED && "$rc" != 1 ]]; then
    grep -v '^SCANNED' <<<"$out" | head -n 10
  fi
}

# shellcheck disable=SC2329 # the row mutators below are invoked indirectly, by name, from row()
noop() { :; }
replace_line() { # replace_line <dir> <relative path> <exact old line> <new line>
  assert_fixture_dir "$1"
  python3 - "$1/$2" "$3" "$4" <<'PY'
import sys
path, old, new = sys.argv[1:4]
with open(path, encoding="utf-8") as fh:
    lines = fh.read().split("\n")
hits = [i for i, ln in enumerate(lines) if ln.strip() == old]
if len(hits) != 1:
    sys.exit("replace_line: expected exactly one line equal to %r, found %d" % (old, len(hits)))
indent = lines[hits[0]][: len(lines[hits[0]]) - len(lines[hits[0]].lstrip())]
lines[hits[0]] = indent + new
with open(path, "w", encoding="utf-8") as fh:
    fh.write("\n".join(lines))
PY
}
set_e2e_tag() { # set_e2e_tag <dir> <version>: the ci.yml e2e job's container tag only
  job_edit "$1" .github/workflows/ci.yml e2e 'playwright:v[^-@]+-' "playwright:v$2-"
}
set_json() { # set_json <dir> <relative path> <python statement over d>
  assert_fixture_dir "$1"
  python3 - "$1/$2" "$3" <<'PY'
import json, sys
path, stmt = sys.argv[1], sys.argv[2]
with open(path, encoding="utf-8") as fh:
    d = json.load(fh)
exec(stmt)
with open(path, "w", encoding="utf-8") as fh:
    json.dump(d, fh, indent=2)
    fh.write("\n")
PY
}

host_wf() { # host_wf <runs-on> <run line(s), already indented for a block scalar>
  printf 'name: pwpin\non: workflow_dispatch\njobs:\n  browsers:\n    runs-on: %s\n    steps:\n      - run: |\n%s\n' "$1" "$2"
}

REL=.github/workflows/web-platform-release.yml
INSTALL_LINE='run: npx playwright install --with-deps chromium'

echo "=== Control ==="
row C0 GREEN - "$REL" noop

echo "=== Mutation rows (must be RED) ==="
row M1 RED 'BAD HOSTJOB.*live-verify.*ubuntu-latest' "$REL" set_runs_on ubuntu-latest
row M2 RED 'BAD HOSTJOB.*live-verify.*ubuntu-26\.04' "$REL" set_runs_on ubuntu-26.04
row M3 RED 'BAD HOSTJOB.*live-verify.*matrix\.os' "$REL" set_runs_on '${{ matrix.os }}'
row M4 RED 'BAD HOSTJOB.*pwpin-m4\.yml' .github/workflows/pwpin-m4.yml \
  write_file .github/workflows/pwpin-m4.yml "$(host_wf ubuntu-latest '          bunx playwright install chromium')"
row M5 RED 'BAD HOSTJOB.*pwpin-m5\.yml' .github/workflows/pwpin-m5.yml \
  write_file .github/workflows/pwpin-m5.yml "$(host_wf ubuntu-latest '          npx -y playwright@1.58.2 install --with-deps chromium')"
row M6 RED 'BAD HOSTJOB.*pwpin-m6\.yml' .github/workflows/pwpin-m6.yml \
  write_file .github/workflows/pwpin-m6.yml "$(host_wf ubuntu-latest "$(printf '          npx playwright \\\n            install chromium')")"
row M8 RED 'BAD CENSUS.*pwpin-m8/action\.yml' .github/actions/pwpin-m8/action.yml \
  write_file .github/actions/pwpin-m8/action.yml "$(printf 'name: pwpin-m8\nruns:\n  using: composite\n  steps:\n    - run: npx playwright install chromium\n      shell: bash')"
row M9 RED 'BAD PKGSCRIPT.*apps/web-platform/package\.json.*pw:install' apps/web-platform/package.json \
  set_json apps/web-platform/package.json 'd.setdefault("scripts", {})["pw:install"] = "playwright install chromium"'
row M10 RED 'BAD LOCKFILE: 1\.60\.0' apps/web-platform/package-lock.json \
  set_json apps/web-platform/package-lock.json 'd["packages"]["node_modules/@playwright/test"]["version"] = "1.60.0"'
row M11 RED 'FLOOR: found 0 host-installing' "$REL" replace_line "$REL" "$INSTALL_LINE" 'run: echo removed'
row M12 RED 'BAD E2E: 0\.0\.0' .github/workflows/ci.yml set_e2e_tag 0.0.0
row M13 RED 'BAD HOSTJOB.*live-verify.*self-hosted' "$REL" set_runs_on '[ubuntu-24.04, self-hosted]'
row M14 RED 'BAD HOSTJOB.*live-verify.*\["ubuntu-latest"\]' "$REL" set_runs_on '[ubuntu-latest]'
row M15 RED 'BAD HOSTJOB.*live-verify.*group' "$REL" set_runs_on '{group: x}'

echo "=== Must-PASS rows (non-canonical but compliant) ==="
row H2 GREEN - .github/workflows/pwpin-h2.yml write_file .github/workflows/pwpin-h2.yml \
  "$(printf 'name: pwpin\non: workflow_dispatch\njobs:\n  browsers:\n    runs-on: ubuntu-latest\n    container:\n      image: mcr.microsoft.com/playwright:v1.58.2-jammy\n    steps:\n      - run: npx playwright install chromium')"
row H3 GREEN - "$REL" set_runs_on '[ubuntu-22.04]'
row H4 GREEN - .github/workflows/pwpin-h4.yml write_file .github/workflows/pwpin-h4.yml \
  "$(host_wf ubuntu-latest "$(printf '          # npx playwright install chromium\n          echo hi')")"
row H5 GREEN - .github/workflows/pwpin-h5.yml write_file .github/workflows/pwpin-h5.yml \
  "$(host_wf ubuntu-latest '          npm install --no-save playwright@1.60.0')"
row H6 GREEN - scripts/pwpin-h6.sh write_file scripts/pwpin-h6.sh \
  "$(printf '#!/usr/bin/env bash\n# npx playwright install chromium\necho hi')"

echo "=== Harness row H1: a neutered per-job loop trips the host-job floor ==="
H1_COPY="$SANDBOX/h1-suite.sh"
assert_fixture_dir "$SANDBOX"
sed 's/for job_name, job in jobs.items():  # per-job-check/for job_name, job in []:  # per-job-check/' "$SELF" >"$H1_COPY"
check "H1: the neutering edit landed" bash -c '! cmp -s "$1" "$2"' _ "$SELF" "$H1_COPY"
h1_out="$(PWPIN_SCAN_ONLY=1 bash "$H1_COPY" "$BASE" 2>&1)"
h1_rc=$?
check "H1: the neutered analyser is RED (rc=$h1_rc)" test "$h1_rc" = 1
check "H1: RED through the host-job floor" grep -qE '^FLOOR: found 0 host-installing' <<<"$h1_out"

echo ""
SELFTEST_PASSES=1
REAL=$((passes - SELFTEST_PASSES))
MIN_CASES=79
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'anti-vacuity floor tripped: only %s case(s) ran, expected at least %s\n' "$cases" "$MIN_CASES"
  exit 1
fi
if (( passes + fails != cases )); then
  printf 'ACCOUNTING: %s passed + %s failed != %s cases; a verdict was dropped\n' "$passes" "$fails" "$cases"
  exit 1
fi
printf '=== %s passed (%s real), %s failed, %s cases ===\n' "$passes" "$REAL" "$fails" "$cases"
if (( fails > 0 )); then
  printf 'FAILED: %s\n' "${FAILURES[@]}"
  exit 1
fi
exit 0
