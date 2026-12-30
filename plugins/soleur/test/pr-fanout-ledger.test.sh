#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Guard 2 — the PR fan-out ledger (ADR-216 addendum 2026-09-14).
#
# PROPERTY. Every workflow that fires on a pull-request PUSH has a row in
# scripts/pr-fanout-ledger.txt that names its consequence, bounds its DECLARED
# job count, and records its `paths` and `cancel` shape — and no ledger row
# outlives its workflow. The set of firing workflows is a generator: a new file
# with `on: pull_request` costs runner slots on every push to every open PR,
# and nothing else in the tree notices. This suite is the thing that notices.
#
# ASSEMBLY. The chokepoint is the PyYAML enumerator below over
# `${PR_FANOUT_WORKFLOWS_DIR:-.github/workflows}/*.yml`. The column
# definitions live ONCE, in the ledger header (scripts/pr-fanout-ledger.txt);
# the enumerator implements them and this comment only names what it reaches:
#   - direct triggers: `on.pull_request` / `on.pull_request_target` (dict, list
#     or string form of `on:`; PyYAML parses a bare `on` key as True), unless
#     `types:` is present and omits `synchronize`;
#   - TRANSITIVE triggers: `on.workflow_run` naming a firing workflow's `name:`
#     with no `branches`/`branches-ignore` filter fires once per PR push too
#     (fix-constraints-stage-b.yml), so it is enumerated to a fixpoint;
#   - `jobs`: `len(jobs)`, where a `uses: ./.github/workflows/<callee>` job
#     counts the callee's declared jobs (it dispatches them), not 1;
#   - `cancel`: yes only when the enumerator can PROVE it — cancel form is
#     `true` or ci.yml's `${{ github.event_name == 'pull_request' }}` ternary
#     AND the group is keyed on a per-PR ref AND carries no per-run/per-SHA
#     token (`github.sha`, `run_id`, `head.sha`, ... — a group that mixes both
#     never collides across pushes, so it never cancels). Any other
#     cancel-in-progress spelling fails closed (A4c);
#   - A6: every block using the ternary form must carry ci.yml's group
#     expression byte-for-byte, so a copy regressed to a per-ref-only group
#     (the #7931 class on a `push: main` arm) cannot hide behind cancel=yes.
#
# BOTH SIDES ARE DERIVED INDEPENDENTLY. The real set never comes from the
# ledger's own row count — see Part B row 11 in the plan (a one-time harness
# verification: wiring A1 to the ledger's own set turns row 1 green).
#
# PART A runs against the tree. PART B (mutation battery) re-invokes Part A
# against a FRESH temp copy per mutant, with the assertion floor disabled, and
# requires each mutant to fail on the NAMED row. Every Part A row is driven RED
# at least once there. Mutants name live workflows (ci.yml, pr-quality-guards,
# secret-scan, infra-validation, cla) on purpose: a rename reds the HARNESS
# (assert_landed) rather than the guard, which is the loud direction.
#
# Env overrides: PR_FANOUT_WORKFLOWS_DIR, PR_FANOUT_LEDGER, PR_FANOUT_PARTS
# (default AB; children run A), PR_FANOUT_MIN_CASES (the A7 floor; children
# run 0).
#
# Auto-discovered by scripts/test-all.sh (`plugins/soleur/test/*.test.sh`),
# `test-scripts` shard. Requires python3 + PyYAML (as the drift suite and
# c4-count-parity already do).
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"

SUITE_TMP="$(mktemp -d -t pr-fanout-suite.XXXXXXXX -p "$TMPDIR")" || {
  echo "FAIL: mktemp -d failed" >&2; exit 2; }
# Installed BEFORE test-helpers.sh is sourced so the helpers compose their own
# sandbox cleanup onto it rather than replacing it. Every per-mutant copy in
# Part B is minted under SUITE_TMP, so this one rm removes them all.
trap 'rm -rf "$SUITE_TMP"' EXIT

# shellcheck source=plugins/soleur/test/test-helpers.sh
source "$SCRIPT_DIR/test-helpers.sh"   # PASS / FAIL / SKIPPED counters + print_results
# test-helpers.sh opens with `set -euo pipefail`; this suite is accumulate-then-
# exit (a failing lookup must print a FAIL line, not abort before A7), so errexit
# is switched back off right after the source. Neither sibling battery sources
# the helpers; this one does, for print_results only.
set +e

python3 -c 'import yaml' 2>/dev/null || { echo "FAIL: PyYAML is required" >&2; exit 2; }

WF_DIR="${PR_FANOUT_WORKFLOWS_DIR:-$REPO_ROOT/.github/workflows}"
LEDGER="${PR_FANOUT_LEDGER:-$REPO_ROOT/scripts/pr-fanout-ledger.txt}"
PARTS="${PR_FANOUT_PARTS:-AB}"
SELF="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
A0_FLOOR=15
# The shared quote-aware `if:` splitter (scripts/lib/gha_if_split.py, also imported by
# scripts/probe-merge-group-coverage.sh). Derived from THIS script's directory and passed
# into the stdin heredocs, which have no __file__; never from the repo root.
GHA_LIB_DIR="$SCRIPT_DIR/../../../scripts/lib"

# A8 exemptions (#14319, CTO T12): jobs whose job-level `if:` carries always() without a
# top-level !cancelled() on purpose. Keyed <file>:<job-id>; the value is the reason. This
# literal is the source of truth the ADR-216 addendum names; a fourth key needs a review that
# reads this line. A key that is not an in-scope, non-compliant A8 record, for ANY reason
# (absent, renamed, compliant, dropped always(), moved out of scope), FAILs as stale.
declare -A EXEMPT=(
  ["ci.yml:test"]="required context (ADR-032): a skipped required check can pass fail-open"
  ["infra-validation.yml:infra-validate-required"]="advisory aggregator (not a required context): seconds-long, holds only its own workflow's group"
  ["infra-validation.yml:deploy-script-tests-done"]="advisory aggregator (not a required context): classifies a cancelled run on purpose, seconds-long"
)
# The compliant in-scope records A8 must contain AT LEAST (a superset check: a future
# compliant job never reddens it; a fixed job that silently left scope does).
A8_COMPLIANT_MIN="ci.yml:oracle-index-check pr-quality-guards.yml:quality-advisory skill-security-scan-corpus.yml:calibration validate-vector-config.yml:validate-vector-config"

# CASES is incremented at every CALL SITE, never inside pass()/fail(), so the A7
# floor moves independently of the verdict machinery it backstops (ADR-193).
CASES=0
pass() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
fail() {
  echo "  FAIL: $1"
  [[ $# -ge 2 ]] && echo "    expected: $2"
  [[ $# -ge 3 ]] && echo "    actual:   $3"
  FAIL=$((FAIL + 1))
}
# Instrument self-test: drive both helpers once and require both counters to
# move, reported by a direct exit. A neutered fail() that takes the pass branch
# leaves CASES and the A7 floor intact, so nothing else here can see it.
_p0=$PASS; _f0=$FAIL
pass "instrument" >/dev/null; fail "instrument" >/dev/null
if [[ "$PASS" -ne $((_p0 + 1)) || "$FAIL" -ne $((_f0 + 1)) ]]; then
  echo "FAIL: instrument self-test — pass()/fail() did not move their counters" >&2
  exit 2
fi
PASS=$_p0; FAIL=$_f0

# The accepted spellings and group shapes are emitted by the enumerator itself
# (SPEC records) so the messages below cannot drift from the scorer.
ACCEPTED_SPELLINGS=""
GROUP_SHAPES=""

# ── The enumerator ───────────────────────────────────────────────────────────
# Emits one TSV record per *.yml / *.yaml in WF_DIR:
#   SPEC spellings <text>                                 the accepted cancel-in-progress spellings
#   SPEC shapes <text>                                    the accepted per-PR group shapes
#   FIRE <file> <jobs> <paths> <cancel> <bad-forms> <tgroup>  a firing workflow
#   SYM  <file>                                           a symlink (rejected via lstat)
#   ERR  <file> <message>                                 unparseable / not a mapping
#   CWF  <file> <wfconc yes|no> <prt yes|no> <members>    A8: one per firing workflow
#   CANC <file> <job> <in|out> <complies yes|no>          A8: one per always() job of a
#                                                         firing workflow with a
#                                                         workflow-level concurrency: key
# <bad-forms> is `-` or a `|`-joined list of `<scope>=<expr>` for every
# cancel-in-progress value that is none of the accepted spellings. <tgroup> is
# `-` or the US(0x1f)-joined group expressions of every block using the ternary
# form (A6 compares them to ci.yml's; `|` cannot be the joiner, the idiom
# itself contains `||`). A8 decisions are made HERE, by classify() in
# scripts/lib/gha_if_split.py, and only the verdict is emitted: a block-scalar
# `if:` holds newlines and would break this line-based TSV.
enumerate() { # <dir> -> TSV on stdout
  PR_FANOUT_ENUM_DIR="$1" PR_FANOUT_GHA_LIB="$GHA_LIB_DIR" python3 - <<'PY'
import os, re, sys, yaml
LOADER = getattr(yaml, "CSafeLoader", yaml.SafeLoader)
sys.path.insert(0, os.environ["PR_FANOUT_GHA_LIB"])
from gha_if_split import classify
d = os.environ["PR_FANOUT_ENUM_DIR"]
TERNARY = "${{ github.event_name == 'pull_request' }}"
SPELLINGS = "true | false | " + TERNARY
SHAPES = ("github.ref | github.head_ref | github.ref_name | github.event.number"
          " | github.event.pull_request.number | github.event.pull_request.head.ref")
GROUP_RE = re.compile(r"github\.(ref|head_ref|ref_name|event\.number|event\.pull_request\.number|event\.pull_request\.head\.ref)\b")
# A per-run / per-SHA token anywhere in the group makes the key unique per
# push, so the group never collides and a superseded push is never cancelled,
# whatever else the expression mentions.
PERSHA_RE = re.compile(r"github\.(sha|run_id|run_number|run_attempt|event\.pull_request\.head\.sha|event\.workflow_run\.head_sha|event\.after)\b")
# ci.yml's idiom `event_name == 'pull_request' && <per-PR ref> || github.sha` keys
# per-ref ON pull_request and per-SHA elsewhere; the sha arm is not a per-run
# token on the PR path, so it is folded to its ref arm before the check.
TERNARY_GROUP_RE = re.compile(r"github\.event_name == 'pull_request' && (github\.[A-Za-z_.]+) \|\| github\.sha")

def norm_on(on):
    if on is None:
        return {}
    if isinstance(on, str):
        return {on: None}
    if isinstance(on, list):
        return {k: None for k in on}
    if isinstance(on, dict):
        return on
    return {}

def direct(on):
    for k in ("pull_request", "pull_request_target"):
        if k not in on:
            continue
        v = on[k] or {}
        if not isinstance(v, dict):
            v = {}
        t = v.get("types")
        if t is None:
            return True, v
        if isinstance(t, str):
            t = [t]
        if isinstance(t, list) and "synchronize" in t:
            return True, v
    return False, None

def chained(on, firing_names):
    # on.workflow_run naming a firing workflow with no branch filter fires
    # once per run of that workflow, i.e. once per PR push.
    v = on.get("workflow_run")
    if not isinstance(v, dict):
        return False
    if "branches" in v or "branches-ignore" in v:
        return False
    w = v.get("workflows") or []
    if isinstance(w, str):
        w = [w]
    return any(str(x) in firing_names for x in w)

def cancel_form(v):
    if v is None or v is False:
        return "false"
    if v is True:
        return "true"
    s = re.sub(r"\s+", " ", str(v).strip())
    if s.lower() in ("true", "false"):
        return s.lower()
    return s

docs = {}
out = ["SPEC\tspellings\t" + SPELLINGS, "SPEC\tshapes\t" + SHAPES]
for f in sorted(os.listdir(d)):
    if not (f.endswith(".yml") or f.endswith(".yaml")):
        continue
    p = os.path.join(d, f)
    if os.path.islink(p):
        out.append("SYM\t%s" % f)
        continue
    if not os.path.isfile(p):
        continue
    try:
        with open(p) as fh:
            doc = yaml.load(fh, Loader=LOADER)
    except Exception as e:  # noqa: BLE001 - fail closed on any parse error
        out.append("ERR\t%s\t%s" % (f, str(e).replace("\n", " ")[:160]))
        continue
    if doc is None:
        continue
    if not isinstance(doc, dict):
        out.append("ERR\t%s\tdocument is not a mapping" % f)
        continue
    docs[f] = doc

firing = {}   # file -> trigger dict (paths live there) or {} for chained
for f, doc in docs.items():
    ok, trig = direct(norm_on(doc.get("on", doc.get(True))))
    if ok:
        firing[f] = trig
changed = True
while changed:
    changed = False
    names = {str(docs[f].get("name", "")) for f in firing}
    for f, doc in docs.items():
        if f in firing:
            continue
        if chained(norm_on(doc.get("on", doc.get(True))), names):
            firing[f] = {}
            changed = True

def job_count(doc):
    jobs = doc.get("jobs") or {}
    if not isinstance(jobs, dict):
        return 0
    n = 0
    for j in jobs.values():
        uses = j.get("uses") if isinstance(j, dict) else None
        callee = None
        if isinstance(uses, str) and uses.startswith("./"):
            callee = docs.get(os.path.basename(uses.split("@", 1)[0]))
        if isinstance(callee, dict) and isinstance(callee.get("jobs"), dict):
            n += len(callee["jobs"])
        else:
            n += 1
    return n

for f in sorted(firing):
    doc, trig = docs[f], firing[f]
    jobs = doc.get("jobs") or {}
    if not isinstance(jobs, dict):
        jobs = {}
    paths = "yes" if ("paths" in trig or "paths-ignore" in trig) else "no"
    blocks = []
    if doc.get("concurrency") is not None:
        blocks.append(("workflow", doc["concurrency"]))
    for jn, j in jobs.items():
        if isinstance(j, dict) and j.get("concurrency") is not None:
            blocks.append((str(jn), j["concurrency"]))
    cancel = "no"
    bad, tgroups = [], []
    for scope, c in blocks:
        if isinstance(c, dict):
            grp = re.sub(r"\s+", " ", str(c.get("group", "")).strip())
            form = cancel_form(c.get("cancel-in-progress"))
        else:
            grp = str(c)          # string shorthand: group only, cancel defaults false
            form = "false"
        if form not in ("true", "false", TERNARY):
            bad.append("%s=%s" % (scope, form))
            continue
        if form == TERNARY:
            tgroups.append(grp)
        folded = TERNARY_GROUP_RE.sub(r"\1", grp)
        if form != "false" and GROUP_RE.search(folded) and not PERSHA_RE.search(folded):
            cancel = "yes"
    out.append("FIRE\t%s\t%d\t%s\t%s\t%s\t%s" % (
        f, job_count(doc), paths, cancel,
        "|".join(bad) if bad else "-", "\x1f".join(tgroups) if tgroups else "-"))

# A8 — the cancellation census (#14319). Scope: the firing set above, narrowed to
# workflows with a WORKFLOW-level concurrency: key whatever cancel-in-progress says (the
# repo-wide reaper cancels superseded PR runs of any of them, ADR-216). A member is a job
# whose job-level if: contains always(); classify() decides scope and compliance.
for f in sorted(firing):
    doc = docs[f]
    jobs = doc.get("jobs") or {}
    if not isinstance(jobs, dict):
        jobs = {}
    wfconc = doc.get("concurrency") is not None
    prt = "pull_request_target" in norm_on(doc.get("on", doc.get(True)))
    members = []
    for jn, j in jobs.items():
        if not isinstance(j, dict):
            continue
        member, in_scope, complies = classify(j.get("if"))
        if member:
            members.append((str(jn), in_scope, complies))
    out.append("CWF\t%s\t%s\t%s\t%d" % (f, "yes" if wfconc else "no", "yes" if prt else "no", len(members)))
    if not wfconc:
        continue
    for jn, in_scope, complies in members:
        out.append("CANC\t%s\t%s\t%s\t%s" % (f, jn, "in" if in_scope else "out", "yes" if complies else "no"))
sys.stdout.write("\n".join(out) + "\n")
PY
}

# ── Part A ───────────────────────────────────────────────────────────────────
run_part_a() {
  echo "=== PART A: ledger vs tree ($WF_DIR) ==="
  local enum="$SUITE_TMP/enum.$$.tsv" rc=0
  enumerate "$WF_DIR" > "$enum" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    echo "FAIL: enumerator exited $rc over $WF_DIR — fail closed" >&2
    exit 1
  fi
  ACCEPTED_SPELLINGS="$(awk -F'\t' '$1=="SPEC" && $2=="spellings"{print $3}' "$enum")"
  GROUP_SHAPES="$(awk -F'\t' '$1=="SPEC" && $2=="shapes"{print $3}' "$enum")"

  # A-sym / A-err: a symlinked or unparseable workflow is never silently skipped.
  local f msg
  while IFS=$'\t' read -r f; do
    CASES=$((CASES + 1))
    fail "A-sym $f is a symlink — workflows are read via lstat and a link is rejected; replace it with the real file"
  done < <(awk -F'\t' '$1=="SYM"{print $2}' "$enum")
  while IFS=$'\t' read -r f msg; do
    CASES=$((CASES + 1))
    fail "A-err $f could not be parsed ($msg) — fail closed: fix the YAML, the enumerator cannot score it"
  done < <(awk -F'\t' '$1=="ERR"{print $2"\t"$3}' "$enum")

  # A0 — vacuity floor on the ENUMERATOR, a direct exit. `found` is a computed
  # count (deliberately not a counter this file increments, so it sits outside
  # scripts/guard-vacuity-floor.test.sh's population); an unreadable tree must
  # never reach print_results at all.
  local found
  found="$(awk -F'\t' '$1=="FIRE"' "$enum" | wc -l | tr -d '[:space:]')"
  if ! [[ "$found" =~ ^[0-9]+$ ]]; then
    echo "FAIL: A0 enumerator count is not a number: '$found'" >&2
    exit 1
  fi
  if [[ "$found" -lt "$A0_FLOOR" ]]; then
    echo "FAIL: A0 vacuity floor: $found firing workflows found in $WF_DIR ($found < $A0_FLOOR) — the tree is unreadable or the enumerator broke; this is not a clean ledger" >&2
    exit 1
  fi
  CASES=$((CASES + 1))
  pass "A0 enumerator found $found firing workflows ($found >= $A0_FLOOR)"

  # A-parse — every non-comment ledger line has exactly 5 TAB-separated fields.
  if [[ ! -f "$LEDGER" ]]; then
    echo "FAIL: ledger $LEDGER not found" >&2
    exit 1
  fi
  local rows="$SUITE_TMP/rows.$$.tsv" ln nf
  # Comment lines are leading-# only; blank lines are ignored.
  awk -F'\t' '!/^#/ && NF>0 {print NR"\t"NF"\t"$0}' "$LEDGER" > "$rows"
  while IFS=$'\t' read -r ln nf _rest; do
    CASES=$((CASES + 1))
    if [[ "$nf" -eq 5 ]]; then
      pass "A-parse line $ln: 5 TAB-separated columns"
    else
      fail "A-parse line $ln: expected 5 TAB-separated columns, got $nf (spaces are not separators)" \
        "<workflow><TAB><jobs><TAB><paths><TAB><cancel><TAB><consequence>" \
        "$(sed -n "${ln}p" "$LEDGER")"
    fi
  done < "$rows"

  # Ledger lookups keyed by workflow name (only well-formed rows).
  local lrows="$SUITE_TMP/ledger-rows.$$.tsv"
  awk -F'\t' '!/^#/ && NF==5' "$LEDGER" > "$lrows"

  # A1 — every firing workflow has a row. One summary line prints both counts
  # (AC12); each missing file is its own FAIL that prints the ENUMERATOR'S OWN
  # reading of the file as the row to add (jobs/paths/cancel already derived),
  # so the reader supplies only the consequence.
  local firing ledgered missing=0 ej ep ec
  firing="$found"
  ledgered="$(wc -l < "$lrows" | tr -d '[:space:]')"
  while IFS=$'\t' read -r f ej ep ec; do
    if ! awk -F'\t' -v w="$f" '$1==w{found=1} END{exit !found}' "$lrows"; then
      missing=$((missing + 1))
      CASES=$((CASES + 1))
      fail "A1 $f fires on a PR push but has no ledger row in $(basename "$LEDGER") — three honest exits: (1) add the row ${f}<TAB>${ej}<TAB>${ep}<TAB>${ec}<TAB><consequence: what breaks if it does not run on every PR push>; (2) drop pull_request from its on: block (or add branches: to its workflow_run); (3) gate types: to opened/closed only"
    fi
  done < <(awk -F'\t' '$1=="FIRE"{print $2"\t"$3"\t"$4"\t"$5}' "$enum")
  CASES=$((CASES + 1))
  if [[ "$missing" -eq 0 ]]; then
    pass "A1 $firing firing / $ledgered ledgered — every firing workflow has a row"
  else
    fail "A1 $firing firing / $ledgered ledgered — $missing firing workflow(s) have no row"
  fi

  # ci.yml's ternary group is the reference every other ternary block must equal.
  local ci_tgroup
  ci_tgroup="$(awk -F'\t' '$1=="FIRE" && $2=="ci.yml"{print $7; exit}' "$enum")"

  # A2..A6 — per row, a fixed 8 cases each (A-parse above, A2, A3, A4, A4b, A4c,
  # A5, A6) so the A7 floor derives from the row count.
  local w jobs paths cancel cons declared fpaths fcancel bad tgroup nwords g
  while IFS=$'\t' read -r w jobs paths cancel cons; do
    # A2 — the row names a file that exists AND fires.
    CASES=$((CASES + 1))
    if ! awk -F'\t' -v w="$w" '$1=="FIRE" && $2==w{found=1} END{exit !found}' "$enum"; then
      if [[ -e "$WF_DIR/$w" ]]; then
        fail "A2 row for $w but $w does not fire on a PR push — delete the row, or restore the trigger"
      else
        fail "A2 row for $w but $WF_DIR/$w does not exist — delete the row, or restore the file"
      fi
      continue
    fi
    pass "A2 $w exists and fires"
    IFS=$'\t' read -r declared fpaths fcancel bad tgroup < <(awk -F'\t' -v w="$w" '$1=="FIRE" && $2==w{print $3"\t"$4"\t"$5"\t"$6"\t"$7; exit}' "$enum")

    # A3 — declared jobs <= the row (the row is a CEILING).
    CASES=$((CASES + 1))
    if [[ "$jobs" =~ ^[0-9]+$ ]] && [[ "$declared" -le "$jobs" ]]; then
      pass "A3 $w: $declared declared <= row $jobs"
    else
      fail "A3 $w: $declared declared, row allows $jobs — fold the new job into an existing job as a step (as #8149 did), or raise the row and name why; do not delete the job to satisfy the ledger"
    fi

    # A4 — paths flag equality.
    CASES=$((CASES + 1))
    if [[ "$paths" == "$fpaths" ]]; then
      pass "A4 $w: paths=$paths"
    else
      fail "A4 $w: row says paths=$paths, the trigger says paths=$fpaths — edit the row or the file, and name why"
    fi

    # A4b — cancel flag equality (form AND group shape AND no per-run token).
    CASES=$((CASES + 1))
    if [[ "$cancel" == "$fcancel" ]]; then
      pass "A4b $w: cancel=$cancel"
    else
      fail "A4b $w: row says cancel=$cancel, the file says cancel=$fcancel — cancel=yes needs ALL of: the form (cancel-in-progress in: $ACCEPTED_SPELLINGS, not false), a group keyed on one of: $GROUP_SHAPES, and no per-run token in the group (github.sha, run_id, head.sha, ...); edit the row or the file, and name why"
    fi

    # A4c — an unrecognised cancel-in-progress spelling fails closed.
    CASES=$((CASES + 1))
    if [[ "$bad" == "-" ]]; then
      pass "A4c $w: every cancel-in-progress value is an accepted spelling"
    else
      fail "A4c $w: cancel-in-progress '$bad' is not an accepted spelling — accepted verbatim: $ACCEPTED_SPELLINGS; the enumerator cannot score it either way"
    fi

    # A5 — consequence >= 4 words, and a cancel=no row says why (the header's
    # definition: "or why cancel is no").
    CASES=$((CASES + 1))
    nwords="$(printf '%s' "$cons" | wc -w | tr -d '[:space:]')"
    if [[ "$nwords" -lt 4 ]]; then
      fail "A5 $w: consequence has $nwords word(s), need >= 4 — a row with no consequence is a row that should not exist"
    elif [[ "$cancel" == "no" ]] && ! printf '%s' "$cons" | grep -ci >/dev/null 'no cancel'; then
      fail "A5 $w: cancel=no but the consequence never says why (expected the phrase 'no cancel: <reason>') — a superseded push leaves this run on the pool; name the state it holds or the rollout it awaits"
    else
      pass "A5 $w: consequence has $nwords words"
    fi

    # A6 — every block using ci.yml's ternary form carries ci.yml's GROUP too.
    # A4b scores the group semantically, so a copy regressed to a per-ref-only
    # group with the ternary (the #7931 class on a push: main arm) would still
    # read cancel=yes; this pins the replicated block to its source.
    CASES=$((CASES + 1))
    if [[ "$tgroup" == "-" ]]; then
      pass "A6 $w: no ternary-form concurrency block (n/a)"
    elif [[ -z "$ci_tgroup" || "$ci_tgroup" == "-" ]]; then
      fail "A6 $w: uses the ternary cancel form but ci.yml's reference group could not be read — fail closed"
    else
      local a6_ok=1
      # printf '%s\n': without the trailing newline `read` skips the final line
      # and the comparison never runs (caught by B6f on first run).
      local a6_n=0
      while IFS= read -r g; do a6_n=$((a6_n + 1)); [[ "$g" == "$ci_tgroup" ]] || a6_ok=0; done < <(printf '%s\n' "$tgroup" | tr '\037' '\n')
      [[ "$a6_n" -ge 1 ]] || a6_ok=0
      if [[ "$a6_ok" -eq 1 ]]; then
        pass "A6 $w: ternary-form block carries ci.yml's group verbatim"
      else
        fail "A6 $w: ternary-form concurrency block does not carry ci.yml's group" "$ci_tgroup" "$tgroup"
      fi
    fi
  done < "$lrows"

  run_a8 "$enum"
}

# A8 — cancellation census (#14319; plan Guard 1). In every PR-firing workflow with a
# workflow-level concurrency: key, every job that can run on a pull_request run and whose
# job-level if: contains always() carries !cancelled() as a top-level && conjunct, unless it
# is one of the EXEMPT keys. Without it a superseded run re-spawns the job after the cancel
# and holds the workflow's concurrency group for the job's whole runtime (585 s / 618 s
# measured), freezing the new head's required contexts. Fixed minimum per run: 3 exemption
# checks + 1 precondition + 1 anti-vacuity + >= 3 fixed-job records + 2 named scope lines.
run_a8() { # <enum-file>
  local enum="$1" f job scope ok key conc prt n
  local -A rec=() compliant=()

  while IFS=$'\t' read -r f job scope ok; do
    key="$f:$job"
    rec["$key"]="$scope/$ok"
    if [[ "$scope" == "out" ]]; then
      CASES=$((CASES + 1))
      pass "A8 scope: $key out (a top-level conjunct keeps it off pull_request runs)"
    elif [[ "$ok" == "yes" ]]; then
      compliant["$key"]=1
      CASES=$((CASES + 1))
      pass "A8 $key: !cancelled() is a top-level && conjunct"
    elif [[ -z "${EXEMPT[$key]+x}" ]]; then
      CASES=$((CASES + 1))
      fail "A8 $key: add !cancelled() as a top-level && conjunct (advisory jobs are not exempted)"
    fi
  done < <(awk -F'\t' '$1=="CANC"{print $2"\t"$3"\t"$4"\t"$5}' "$enum")

  # Precondition (fail-closed): the scope rule's `!= 'pull_request'` form is not sound for a
  # workflow that also triggers on pull_request_target, so no in-scope workflow with that
  # trigger may carry an always() job until a scope rule for it exists.
  local pre_bad=0
  while IFS=$'\t' read -r f conc prt n; do
    if [[ "$conc" == "yes" && "$prt" == "yes" && "$n" -gt 0 ]]; then
      pre_bad=$((pre_bad + 1))
      CASES=$((CASES + 1))
      fail "A8: $f is in scope and triggers on pull_request_target; add a scope rule for that trigger"
    fi
  done < <(awk -F'\t' '$1=="CWF"{print $2"\t"$3"\t"$4"\t"$5}' "$enum")
  if [[ "$pre_bad" -eq 0 ]]; then
    CASES=$((CASES + 1))
    pass "A8 precondition: no in-scope pull_request_target workflow has an always() job"
  fi

  # Named scope lines: the two shapes the scope rule turns on, read from the tree.
  CASES=$((CASES + 1))
  if awk -F'\t' '$1=="CWF" && $2=="vendor-pin-verify.yml" && $3=="no"{found=1} END{exit !found}' "$enum"; then
    pass "A8 scope: vendor-pin-verify.yml out (no workflow-level concurrency)"
  else
    fail "A8 scope: vendor-pin-verify.yml is not a firing workflow without workflow-level concurrency" \
      "CWF vendor-pin-verify.yml wfconc=no" "$(awk -F'\t' '$1=="CWF" && $2=="vendor-pin-verify.yml"' "$enum")"
  fi
  CASES=$((CASES + 1))
  if awk -F'\t' '$1=="CWF" && $2=="cla-evidence.yml" && $3=="yes" && $4=="yes" && $5==0{found=1} END{exit !found}' "$enum"; then
    pass "A8 precondition: cla-evidence.yml has no always() job"
  else
    fail "A8 precondition: cla-evidence.yml is not an in-scope pull_request_target workflow with zero always() jobs" \
      "CWF cla-evidence.yml wfconc=yes prt=yes members=0" "$(awk -F'\t' '$1=="CWF" && $2=="cla-evidence.yml"' "$enum")"
  fi

  # Stale exemptions: each key must still be an in-scope, non-compliant record.
  for key in $(printf '%s\n' "${!EXEMPT[@]}" | sort); do
    CASES=$((CASES + 1))
    if [[ "${rec[$key]-}" == "in/no" ]]; then
      pass "A8 exempt $key: ${EXEMPT[$key]}"
    else
      fail "A8 stale exemption $key: delete the row in EXEMPT (pr-fanout-ledger.test.sh)"
    fi
  done

  # Anti-vacuity: the compliant in-scope records contain AT LEAST the pinned four.
  local missing=""
  for key in $A8_COMPLIANT_MIN; do
    [[ -n "${compliant[$key]+x}" ]] || missing+=" $key"
  done
  CASES=$((CASES + 1))
  if [[ -z "$missing" ]]; then
    pass "A8 anti-vacuity: the compliant in-scope records contain all of: $A8_COMPLIANT_MIN"
  else
    fail "A8 anti-vacuity: the compliant in-scope records lack:$missing — each must be an in-scope always() job with a top-level !cancelled() conjunct"
  fi
}

# ── Part B — mutation battery ────────────────────────────────────────────────
# Each mutant gets its OWN fresh copy of the workflows dir + ledger, so a file
# deleted in one row cannot leak into the next. Each mutation is asserted to
# have LANDED (diff against the pristine copy) before the child is read, so a
# no-op sed can never score as "caught".
PRISTINE=""
CONTROL_OUT=""
CONTROL_CASES=""

make_copy() { # -> prints the copy dir; workflows in <dir>/workflows, ledger at <dir>/ledger.txt
  local m
  m="$(mktemp -d -t pr-fanout.XXXXXXXX -p "$SUITE_TMP")" || return 1
  mkdir -p "$m/workflows" || return 1
  cp -r "$WF_DIR"/. "$m/workflows/" || return 1
  cp "$LEDGER" "$m/ledger.txt" || return 1
  printf '%s\n' "$m"
}

run_child() { # <copy-dir> <out-file> [MIN_CASES] -> rc
  local m="$1" out="$2" mc="${3:-0}" rc=0
  assert_fixture_dir "$m"; assert_fixture_dir "$out"   # P1b: both operands provably absolute before the redirect
  PR_FANOUT_PARTS=A PR_FANOUT_MIN_CASES="$mc" \
  PR_FANOUT_WORKFLOWS_DIR="$m/workflows" PR_FANOUT_LEDGER="$m/ledger.txt" \
    bash "$SELF" > "$out" 2>&1 || rc=$?
  return "$rc"
}

assert_landed() { # <row> <copy-dir>
  local row="$1" m="$2"
  CASES=$((CASES + 1))
  if diff -rq "$PRISTINE" "$m" > /dev/null 2>&1; then
    fail "$row mutation did NOT land (copy identical to pristine) — the harness, not the guard, is broken"
    return 1
  fi
  pass "$row mutation landed"
}

# assert_red <row> <rc> <out> <grep-ERE-1> [<grep-ERE-2> ...]
assert_red() {
  local row="$1" rc="$2" out="$3"; shift 3
  local pat
  CASES=$((CASES + 1))
  if [[ "$rc" -eq 0 ]]; then
    fail "$row child exited 0 — mutant SURVIVED" "non-zero exit" "$(tail -5 "$out")"
    return
  fi
  for pat in "$@"; do
    if ! grep -Eq -- "$pat" "$out"; then
      fail "$row child failed but not on the named row" "output matching /$pat/" "$(grep -E 'FAIL' "$out" | head -5)"
      return
    fi
  done
  pass "$row caught (rc=$rc): $(grep -E -m1 -- "$1" "$out")"
}

# assert_green <row> <rc> <out> <grep-ERE>
assert_green() {
  local row="$1" rc="$2" out="$3" pat="$4"
  CASES=$((CASES + 1))
  if [[ "$rc" -ne 0 ]]; then
    fail "$row child exited $rc — a must-PASS mutant went red" "exit 0" "$(grep -E 'FAIL' "$out" | head -5)"
    return
  fi
  if ! grep -Eq -- "$pat" "$out"; then
    fail "$row child green but the row's PASS line is missing" "output matching /$pat/" "$(grep -E 'PASS: A[13] ' "$out" | head -3)"
    return
  fi
  pass "$row green: $(grep -E -m1 -- "$pat" "$out")"
}

# red_mutant <row> <copy> <grep-ERE-1> [<grep-ERE-2> ...] — landed -> child -> red.
red_mutant() {
  local row="$1" m="$2"; shift 2
  local out="$m/child.out" rc=0
  assert_landed "$row" "$m" || return 0
  run_child "$m" "$out" || rc=$?
  assert_red "$row" "$rc" "$out" "$@"
}

# Rewrites <copy>/workflows/<file> through PyYAML with a one-line python edit
# applied to the parsed document `doc` (MUT is passed via env, never
# interpolated into the heredoc).
mutate_yaml() { # <copy> <file> <python-statement>
  MUT_FILE="$1/workflows/$2" MUT="$3" python3 - <<'PY'
import os, yaml
LOADER = getattr(yaml, "CSafeLoader", yaml.SafeLoader)
DUMPER = getattr(yaml, "CSafeDumper", yaml.SafeDumper)
p = os.environ["MUT_FILE"]
with open(p) as fh:
    doc = yaml.load(fh, Loader=LOADER)
exec(os.environ["MUT"])
with open(p, "w") as fh:
    yaml.dump(doc, fh, Dumper=DUMPER, sort_keys=False, width=1000)
PY
}

ledger_row() { # <copy> <workflow> -> the row line
  awk -F'\t' -v w="$2" '!/^#/ && $1==w' "$1/ledger.txt"
}

# classify_triple <if-string> -> "member in_scope complies" as 0/1, from the SAME
# classify() the enumerator calls (scripts/lib/gha_if_split.py).
classify_triple() {
  A8_IF="$1" PR_FANOUT_GHA_LIB="$GHA_LIB_DIR" python3 - <<'PY'
import os, sys
sys.path.insert(0, os.environ["PR_FANOUT_GHA_LIB"])
from gha_if_split import classify
print(" ".join("1" if x else "0" for x in classify(os.environ["A8_IF"])))
PY
}

# a8_unit <row> <want-triple> <if-string> — a classify() unit row (Part B only, 1 case).
a8_unit() {
  local row="$1" want="$2" got
  CASES=$((CASES + 1))
  got="$(classify_triple "$3")"
  if [[ "$got" == "$want" ]]; then
    pass "$row classify -> member in_scope complies = $got"
  else
    fail "$row classify($3)" "$want" "$got"
  fi
}

# job_if <copy> <file> <job> -> the parsed job-level if: on one line (repr), or empty.
job_if() {
  MUT_FILE="$1/workflows/$2" MUT_JOB="$3" python3 - <<'PY'
import os, yaml
LOADER = getattr(yaml, "CSafeLoader", yaml.SafeLoader)
DUMPER = getattr(yaml, "CSafeDumper", yaml.SafeDumper)
with open(os.environ["MUT_FILE"]) as fh:
    doc = yaml.load(fh, Loader=LOADER)
j = (doc.get("jobs") or {}).get(os.environ["MUT_JOB"]) or {}
v = j.get("if")
print(repr(v) if isinstance(v, str) else "")
PY
}

run_part_b() {
  echo "=== PART B: mutation battery ==="
  local m out rc lno
  PRISTINE="$(make_copy)" || { echo "FAIL: could not build the pristine copy" >&2; exit 1; }
  assert_fixture_dir "$PRISTINE"

  # B0 — control: an unmutated copy is green and prints the A1 summary.
  m="$(make_copy)"; assert_fixture_dir "$m"; out="$m/child.out"; rc=0
  run_child "$m" "$out" || rc=$?
  CASES=$((CASES + 1))
  if [[ "$rc" -eq 0 ]] && grep -Eq '^  PASS: A1 [0-9]+ firing / [0-9]+ ledgered' "$out"; then
    CONTROL_OUT="$(grep -E '^  PASS: A1 [0-9]+ firing / [0-9]+ ledgered' "$out")"
    CONTROL_CASES="$(sed -nE 's/^A7 ([0-9]+) assertions ran.*/\1/p' "$out" | head -1)"
    pass "B0 control copy is green (${CONTROL_OUT#  PASS: }; $CONTROL_CASES cases)"
  else
    fail "B0 control copy is NOT green (rc=$rc) — every mutant below is uninterpretable" "rc 0 + A1 summary" "$(grep -E 'FAIL' "$out" | head -5)"
    return
  fi

  # Snapshot numbers the mutants are derived from (never copied from the plan).
  local ci_declared ci_allowed
  ci_declared="$(enumerate "$WF_DIR" | awk -F'\t' '$1=="FIRE" && $2=="ci.yml"{print $3}')"
  ci_allowed="$(ledger_row "$PRISTINE" ci.yml | cut -f2)"

  # B1 — unledgered firing workflow (string-form `on:`); A1 prints the
  # enumerator's own reading (1 job, paths=no, cancel=no) as the row to add.
  m="$(make_copy)"; assert_fixture_dir "$m"
  printf 'name: zz-new\non: pull_request\njobs:\n  one:\n    runs-on: ubuntu-latest\n    steps:\n      - run: true\n' > "$m/workflows/zz-new.yml"
  red_mutant B1 "$m" '^  FAIL: A1 zz-new\.yml fires' 'add the row zz-new\.yml<TAB>1<TAB>no<TAB>no<TAB>' 'drop pull_request' 'gate types:'

  # B2 — ci.yml grows past its row: add (allowed - declared + 1) jobs so the
  # file declares allowed+1 whatever the current declared count is.
  m="$(make_copy)"; assert_fixture_dir "$m"
  local k=$(( ci_allowed - ci_declared + 1 ))
  mutate_yaml "$m" ci.yml "for i in range($k): doc['jobs']['zz-mutant-%d' % i] = {'runs-on': 'ubuntu-latest', 'steps': [{'run': 'true'}]}"
  red_mutant B2 "$m" "^  FAIL: A3 ci\.yml: $((ci_allowed + 1)) declared, row allows $ci_allowed" 'fold the new job' 'do not delete the job'

  # B3 — delete the pr-quality-guards.yml row.
  m="$(make_copy)"; assert_fixture_dir "$m"
  sed -i '/^pr-quality-guards\.yml\t/d' "$m/ledger.txt"
  red_mutant B3 "$m" '^  FAIL: A1 pr-quality-guards\.yml fires' '^  FAIL: A1 [0-9]+ firing / [0-9]+ ledgered'

  # B4 — delete secret-scan.yml from the copy, keep its row (ghost row).
  m="$(make_copy)"; assert_fixture_dir "$m"
  rm -f "$m/workflows/secret-scan.yml"
  red_mutant B4 "$m" '^  FAIL: A2 row for secret-scan\.yml but .*does not exist' 'delete the row'

  # B5 — flip infra-validation.yml's paths flag to no in the ledger.
  m="$(make_copy)"; assert_fixture_dir "$m"
  awk -F'\t' -v OFS='\t' '!/^#/ && $1=="infra-validation.yml"{$3="no"} {print}' "$PRISTINE/ledger.txt" > "$m/ledger.txt"
  red_mutant B5 "$m" '^  FAIL: A4 infra-validation\.yml: row says paths=no, the trigger says paths=yes' 'name why'

  # B6 — no concurrency block in the file while the row says cancel=yes.
  m="$(make_copy)"; assert_fixture_dir "$m"
  mutate_yaml "$m" pr-quality-guards.yml "doc.pop('concurrency', None); [j.pop('concurrency', None) for j in doc['jobs'].values() if isinstance(j, dict)]"
  red_mutant B6 "$m" '^  FAIL: A4b pr-quality-guards\.yml: row says cancel=yes, the file says cancel=no' 'group keyed on'

  # B6b — per-SHA group with cancel-in-progress true, row cancel=yes (group shape).
  m="$(make_copy)"; assert_fixture_dir "$m"
  mutate_yaml "$m" pr-quality-guards.yml "doc['concurrency'] = {'group': 'pqg-\${{ github.event.pull_request.head.sha || github.sha }}', 'cancel-in-progress': True}"
  red_mutant B6b "$m" '^  FAIL: A4b pr-quality-guards\.yml: row says cancel=yes, the file says cancel=no' 'github\.event\.pull_request\.number'

  # B6e — a per-PR ref AND a per-run token in one group: the key never collides
  # across pushes, so nothing is ever cancelled; a presence check on the ref
  # alone would score it yes.
  m="$(make_copy)"; assert_fixture_dir "$m"
  mutate_yaml "$m" pr-quality-guards.yml "doc['concurrency'] = {'group': 'pqg-\${{ github.ref }}-\${{ github.sha }}', 'cancel-in-progress': True}"
  red_mutant B6e "$m" '^  FAIL: A4b pr-quality-guards\.yml: row says cancel=yes, the file says cancel=no' 'no per-run token'

  # B6c — an unrecognised cancel-in-progress expression fails closed (A4c).
  m="$(make_copy)"; assert_fixture_dir "$m"
  mutate_yaml "$m" pr-quality-guards.yml "doc['concurrency'] = {'group': 'pqg-\${{ github.ref }}', 'cancel-in-progress': \"\${{ github.event_name != 'push' }}\"}"
  red_mutant B6c "$m" "^  FAIL: A4c pr-quality-guards[.]yml: cancel-in-progress 'workflow=" "github[.]event_name != 'push' [}][}]' is not an accepted spelling" "accepted verbatim: true [|] false [|] [$][{][{] github[.]event_name == 'pull_request' [}][}];"

  # B6d — a row's TABs replaced with spaces: A-parse names the line.
  m="$(make_copy)"; assert_fixture_dir "$m"
  lno="$({ grep -n $'^cla\.yml\t' "$PRISTINE/ledger.txt" || true; } | cut -d: -f1 | head -1)"
  sed -i "${lno}s/\t/ /g" "$m/ledger.txt"
  red_mutant B6d "$m" "^  FAIL: A-parse line $lno: expected 5 TAB-separated columns, got 1 \\(spaces are not separators\\)"

  # B6f — a ternary-form copy whose group is per-ref only (the #7931 class on a
  # push: main arm): A4b still says yes, A6 pins it to ci.yml's group.
  m="$(make_copy)"; assert_fixture_dir "$m"
  mutate_yaml "$m" secret-scan.yml "doc['concurrency'] = {'group': 'secret-scan-\${{ github.ref }}', 'cancel-in-progress': \"\${{ github.event_name == 'pull_request' }}\"}"
  red_mutant B6f "$m" '^  FAIL: A6 secret-scan\.yml: ternary-form concurrency block does not carry ci\.yml' 'github\.workflow'

  # B7 — blank the consequence on cla.yml's row.
  m="$(make_copy)"; assert_fixture_dir "$m"
  awk -F'\t' -v OFS='\t' '!/^#/ && $1=="cla.yml"{$5=""} {print}' "$PRISTINE/ledger.txt" > "$m/ledger.txt"
  red_mutant B7 "$m" '^  FAIL: A5 cla\.yml: consequence has 0 word\(s\), need >= 4'

  # B7b — a cancel=no row whose consequence no longer says why.
  m="$(make_copy)"; assert_fixture_dir "$m"
  awk -F'\t' -v OFS='\t' '!/^#/ && $1=="cla.yml"{$5="CLA Required ruleset context cla-check via pull_request_target"} {print}' "$PRISTINE/ledger.txt" > "$m/ledger.txt"
  red_mutant B7b "$m" '^  FAIL: A5 cla\.yml: cancel=no but the consequence never says why'

  # B8 — an empty workflows dir: A0 exits 1 directly with `0 < 15`.
  m="$(make_copy)"; assert_fixture_dir "$m"; out="$m/child.out"; rc=0
  rm -rf "$m/workflows" && mkdir -p "$m/workflows"
  assert_landed B8 "$m" && { run_child "$m" "$out" || rc=$?; assert_red B8 "$rc" "$out" "^FAIL: A0 vacuity floor: 0 firing workflows found in .* \\(0 < $A0_FLOOR\\)"; }
  CASES=$((CASES + 1))
  if [[ "$rc" -eq 1 ]] && ! grep -Eq '^=== Results ===' "$out"; then
    pass "B8 A0 exited 1 directly — print_results never reached"
  else
    fail "B8 A0 did not exit directly" "rc 1 and no Results block" "rc=$rc"
  fi

  # B-sym — a symlinked *.yml is rejected via lstat, not followed.
  m="$(make_copy)"; assert_fixture_dir "$m"
  ln -s ci.yml "$m/workflows/zz-link.yml"
  red_mutant B-sym "$m" '^  FAIL: A-sym zz-link\.yml is a symlink'

  # B11 — a workflow_run chained off a firing workflow with no branch filter
  # fires once per PR push and has no row (the fix-constraints-stage-b shape).
  m="$(make_copy)"; assert_fixture_dir "$m"
  printf 'name: zz-chain\non:\n  workflow_run:\n    workflows: [CI]\n    types: [completed]\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: true\n  b:\n    runs-on: ubuntu-latest\n    steps:\n      - run: true\n' > "$m/workflows/zz-chain.yml"
  red_mutant B11 "$m" '^  FAIL: A1 zz-chain\.yml fires' 'add the row zz-chain\.yml<TAB>2<TAB>no<TAB>no<TAB>' 'add branches: to its workflow_run'

  # B12 — a `uses:` job dispatches its local callee's jobs: one ci.yml job body
  # replaced by a 4-job reusable workflow declares allowed+3 slots, not allowed.
  m="$(make_copy)"; assert_fixture_dir "$m"
  printf 'name: zz-reusable\non:\n  workflow_call:\njobs:\n  r1:\n    runs-on: ubuntu-latest\n    steps: [{run: true}]\n  r2:\n    runs-on: ubuntu-latest\n    steps: [{run: true}]\n  r3:\n    runs-on: ubuntu-latest\n    steps: [{run: true}]\n  r4:\n    runs-on: ubuntu-latest\n    steps: [{run: true}]\n' > "$m/workflows/zz-reusable.yml"
  mutate_yaml "$m" ci.yml "k = sorted(doc['jobs'])[0]; doc['jobs'][k] = {'uses': './.github/workflows/zz-reusable.yml'}"
  red_mutant B12 "$m" "^  FAIL: A3 ci\.yml: $((ci_declared + 3)) declared, row allows $ci_allowed"

  # ── A8 cancellation census mutants (#14319; plan Guard 1 matrix) ──────────
  local a8_add='!cancelled[(][)] as a top-level && conjunct'
  local a8_job="{'runs-on': 'ubuntu-latest', 'if': 'always()', 'steps': [{'run': 'true'}]}"
  local a8_stale=' delete the row in EXEMPT [(]pr-fanout-ledger[.]test[.]sh[)]$'

  # B-A8-1 — the guard removed from quality-advisory.
  m="$(make_copy)"; assert_fixture_dir "$m"
  mutate_yaml "$m" pr-quality-guards.yml "j = doc['jobs']['quality-advisory']; j['if'] = j['if'].replace('!cancelled() && ', '')"
  red_mutant B-A8-1 "$m" "^  FAIL: A8 pr-quality-guards[.]yml:quality-advisory: add $a8_add"

  # B-A8-2 — own dispatch: always() -> true in every job-level if: of the in-scope files.
  # Every member drops out, so anti-vacuity reds AND all three exemptions go stale
  # (the "dropped always()" case), exactly three times. apply-sentry-infra.yml and
  # apply-rundevoo-infra.yml left A8 scope in #14320 (job-level concurrency only).
  m="$(make_copy)"; assert_fixture_dir "$m"
  for f in ci.yml pr-quality-guards.yml skill-security-scan-corpus.yml validate-vector-config.yml \
           infra-validation.yml scheduled-real-sdk-ask-probe.yml; do
    mutate_yaml "$m" "$f" "[j.__setitem__('if', __import__('re').sub(r'(?i)always\\s*\\(\\s*\\)', 'true', j['if'])) for j in (doc.get('jobs') or {}).values() if isinstance(j, dict) and isinstance(j.get('if'), str)]"
  done
  red_mutant B-A8-2 "$m" '^  FAIL: A8 anti-vacuity: the compliant in-scope records lack: ci[.]yml:oracle-index-check' "^  FAIL: A8 stale exemption ci[.]yml:test:$a8_stale"
  CASES=$((CASES + 1))
  local nstale
  nstale="$(grep -cE '^  FAIL: A8 stale exemption ' "$m/child.out" 2>/dev/null)"
  if [[ "$nstale" == "3" ]]; then
    pass "B-A8-2 exactly 3 stale-exemption lines"
  else
    fail "B-A8-2 stale-exemption line count" "3" "'$nstale'"
  fi

  # B-A8-3 — a second member named `test` in validate-vector-config.yml: also catches an
  # exemption lookup keyed on the job id alone (ci.yml:test is exempt).
  m="$(make_copy)"; assert_fixture_dir "$m"
  mutate_yaml "$m" validate-vector-config.yml "doc['jobs']['test'] = $a8_job"
  red_mutant B-A8-3 "$m" "^  FAIL: A8 validate-vector-config[.]yml:test: add $a8_add"

  # B-A8-4 — the guard moved into a disjunct. The one CHILD row that proves the enumerator
  # calls the shared classify(): a naive substring check survives every other child row.
  m="$(make_copy)"; assert_fixture_dir "$m"
  mutate_yaml "$m" pr-quality-guards.yml "doc['jobs']['quality-advisory']['if'] = \"always() && (github.event_name == 'x' || !cancelled())\""
  red_mutant B-A8-4 "$m" "^  FAIL: A8 pr-quality-guards[.]yml:quality-advisory: add $a8_add"

  # B-A8-5 — the guard only in a YAML comment, by raw sed on the quality-advisory if: line
  # (PyYAML would drop the comment on a round-trip). First prove the row cannot degrade into
  # B-A8-1: the parsed if: has no !cancelled() AND the raw line still carries it after `#`.
  m="$(make_copy)"; assert_fixture_dir "$m"
  sed -i "s/^    if: always() && !cancelled() && github\\.event_name == 'pull_request'  # /    if: always() \\&\\& github.event_name == 'pull_request'  # !cancelled() /" "$m/workflows/pr-quality-guards.yml"
  CASES=$((CASES + 1))
  local qa_if
  qa_if="$(job_if "$m" pr-quality-guards.yml quality-advisory)"
  if [[ -n "$qa_if" && "$qa_if" != *'!cancelled()'* ]] \
     && grep -Eq "^    if: always\\(\\) && github[.]event_name == 'pull_request'  #.*!cancelled\\(\\)" "$m/workflows/pr-quality-guards.yml"; then
    pass "B-A8-5 shape: parsed if: has no !cancelled(), the raw line carries it in a comment"
  else
    fail "B-A8-5 shape: the comment-only mutation did not produce the intended shape" "parsed if without !cancelled() + raw '#.*!cancelled()'" "$qa_if"
  fi
  red_mutant B-A8-5 "$m" "^  FAIL: A8 pr-quality-guards[.]yml:quality-advisory: add $a8_add"

  # B-A8-7 — !cancelled() added to required ci.yml test: stale (pins the ADR-032 prohibition).
  m="$(make_copy)"; assert_fixture_dir "$m"
  mutate_yaml "$m" ci.yml "j = doc['jobs']['test']; j['if'] = j['if'].replace('always() &&', 'always() && !cancelled() &&', 1)"
  red_mutant B-A8-7 "$m" "^  FAIL: A8 stale exemption ci[.]yml:test:$a8_stale"

  # B-A8-8 — the exempt job renamed: stale (absent job).
  m="$(make_copy)"; assert_fixture_dir "$m"
  mutate_yaml "$m" infra-validation.yml "doc['jobs']['deploy-script-tests-done-renamed'] = doc['jobs'].pop('deploy-script-tests-done')"
  red_mutant B-A8-8 "$m" "^  FAIL: A8 stale exemption infra-validation[.]yml:deploy-script-tests-done:$a8_stale"

  # B-A8-10 — an advisory always() job in a cancel-in-progress: false workflow: the scope
  # keys on the workflow-level concurrency: block, never on cancel.
  m="$(make_copy)"; assert_fixture_dir "$m"
  # (apply-sentry-infra.yml left A8 scope in #14320: its concurrency is job-level on apply.)
  mutate_yaml "$m" scheduled-real-sdk-ask-probe.yml "doc['jobs']['zz-advisory'] = $a8_job"
  red_mutant B-A8-10 "$m" "^  FAIL: A8 scheduled-real-sdk-ask-probe[.]yml:zz-advisory: add $a8_add"

  # B-A8-12 — the PR-excluding conjunct removed from the BLOCK-SCALAR if: of
  # notify-main-failure, by raw sed so the `if: |` survives: proves a multi-line if:
  # reaches the TSV verdict intact.
  m="$(make_copy)"; assert_fixture_dir "$m"
  sed -i "s/^      always() && github\\.event_name == 'push' &&\$/      always() \\&\\&/" "$m/workflows/infra-validation.yml"
  red_mutant B-A8-12 "$m" "^  FAIL: A8 infra-validation[.]yml:notify-main-failure: add $a8_add"

  # B-A8-13 — an always() job in the in-scope pull_request_target workflow: the precondition.
  m="$(make_copy)"; assert_fixture_dir "$m"
  mutate_yaml "$m" cla-evidence.yml "doc['jobs']['zz-always'] = $a8_job"
  red_mutant B-A8-13 "$m" '^  FAIL: A8: cla-evidence[.]yml is in scope and triggers on pull_request_target; add a scope rule for that trigger$'

  # B-A8-14 — an exempt job moved out of scope by a top-level PR-excluding conjunct:
  # stale (the case #14320 will likely hit on the *-required jobs).
  m="$(make_copy)"; assert_fixture_dir "$m"
  mutate_yaml "$m" infra-validation.yml "j = doc['jobs']['infra-validate-required']; j['if'] = \"github.event_name == 'push' && \" + j['if']"
  red_mutant B-A8-14 "$m" "^  FAIL: A8 stale exemption infra-validation[.]yml:infra-validate-required:$a8_stale"

  # classify() unit rows (Part B only; the enumerator calls the same function).
  a8_unit "B-A8-6 wrapper + case spelling" "1 1 0" "\${{ Always() && github.event_name == 'pull_request' }}"
  local fi_moved
  fi_moved="$(MUT_FILE="$PRISTINE/workflows/scheduled-real-sdk-ask-probe.yml" python3 - <<'PY'
import os, yaml
LOADER = getattr(yaml, "CSafeLoader", yaml.SafeLoader)
DUMPER = getattr(yaml, "CSafeDumper", yaml.SafeDumper)
with open(os.environ["MUT_FILE"]) as fh:
    v = ((yaml.load(fh, Loader=LOADER).get("jobs") or {}).get("file-issue") or {}).get("if")
c = "github.event_name != 'pull_request' && "
# Empty when the real if: no longer carries the conjunct: the row then FAILs, never passes.
print(v.replace(c, "", 1) + " || github.event_name != 'pull_request'" if isinstance(v, str) and c in v else "")
PY
)"
  if [[ -n "$fi_moved" ]]; then
    a8_unit "B-A8-11 file-issue's real if: with != 'pull_request' moved into a || disjunct" "1 1 0" "$fi_moved"
  else
    CASES=$((CASES + 1))
    fail "B-A8-11 could not read file-issue's if: with a top-level != 'pull_request' conjunct" "a parsed if:" "(none)"
  fi
  a8_unit "B-A8-H2 swapped + wrapped conjuncts comply" "1 1 1" "\${{ !cancelled() && always() }}"
  a8_unit "B-A8-H3 !cancelled() without always() is no member" "0 1 1" "\${{ !cancelled() }}"
  a8_unit "B-A8-H5 !cancelled() on the second line complies" "1 1 1" $'always() &&\n  !cancelled() && github.event_name == \'pull_request\'\n'
  a8_unit "B-A8-H6 parenthesised PR-excluding predicate stays in scope" "1 1 0" "always() && (github.event_name == 'push' || x)"
  a8_unit "B-A8-H7 top-level || stays in scope" "1 1 0" "always() || github.event_name == 'push'"
  a8_unit "B-A8-H9 a quoted ')' cannot hide the top-level ||" "1 1 0" "always() && github.event_name != 'pull_request' && contains(github.head_ref, ')') || github.event_name == 'pull_request'"
  a8_unit "B-A8-H10 !cancelled() beside a top-level || does not comply" "1 1 0" "always() && !cancelled() || github.event_name == 'pull_request'"
  a8_unit "B-A8-H11 a mixed \${{ }} value is a string to GitHub: in scope, never compliant" "1 1 0" "always() && \${{ !cancelled() }}"
  a8_unit "B-A8-H12 a case-variant == 'Pull_Request' stays in scope" "1 1 0" "always() && github.event_name == 'Pull_Request'"

  # B9 — must PASS: a closed-only workflow with no row (mirrors
  # cleanup-unmerged-bot-branches.yml); the A1 summary is unchanged.
  m="$(make_copy)"; assert_fixture_dir "$m"; out="$m/child.out"; rc=0
  printf 'name: zz-closed\non:\n  pull_request:\n    types: [closed]\njobs:\n  one:\n    runs-on: ubuntu-latest\n    steps:\n      - run: true\n' > "$m/workflows/zz-closed.yml"
  assert_landed B9 "$m" && { run_child "$m" "$out" || rc=$?; assert_green B9 "$rc" "$out" "^${CONTROL_OUT}\$"; }

  # B9b — must PASS: a workflow_run chained off a firing workflow BUT filtered
  # to main (post-merge-monitor.yml's shape) is not a per-PR generator.
  m="$(make_copy)"; assert_fixture_dir "$m"; out="$m/child.out"; rc=0
  printf 'name: zz-main-chain\non:\n  workflow_run:\n    workflows: [CI]\n    types: [completed]\n    branches: [main]\njobs:\n  one:\n    runs-on: ubuntu-latest\n    steps:\n      - run: true\n' > "$m/workflows/zz-main-chain.yml"
  assert_landed B9b "$m" && { run_child "$m" "$out" || rc=$?; assert_green B9b "$rc" "$out" "^${CONTROL_OUT}\$"; }

  # B10 — must PASS: the ci.yml row is an upper bound (row = declared + 3).
  m="$(make_copy)"; assert_fixture_dir "$m"; out="$m/child.out"; rc=0
  awk -F'\t' -v OFS='\t' -v n="$((ci_declared + 3))" '!/^#/ && $1=="ci.yml"{$2=n} {print}' "$PRISTINE/ledger.txt" > "$m/ledger.txt"
  assert_landed B10 "$m" && { run_child "$m" "$out" || rc=$?; assert_green B10 "$rc" "$out" "^  PASS: A3 ci\\.yml: $ci_declared declared <= row $((ci_declared + 3))\$"; }

  # B-A7 — the assertion floor, off-diagonal: floor = actual+1 reds with the
  # direct message; floor = actual-1 stays green. Same unmutated copy.
  CASES=$((CASES + 1))
  if [[ "$CONTROL_CASES" =~ ^[0-9]+$ ]] && [[ "$CONTROL_CASES" -gt 1 ]]; then
    pass "B-A7 control reported $CONTROL_CASES cases"
    m="$(make_copy)"; assert_fixture_dir "$m"; out="$m/child.out"; rc=0
    run_child "$m" "$out" "$((CONTROL_CASES + 1))" || rc=$?
    assert_red "B-A7+1" "$rc" "$out" "^FAIL: only $CONTROL_CASES assertions ran \\(floor $((CONTROL_CASES + 1))\\)"
    m="$(make_copy)"; assert_fixture_dir "$m"; out="$m/child.out"; rc=0
    run_child "$m" "$out" "$((CONTROL_CASES - 1))" || rc=$?
    assert_green "B-A7-1" "$rc" "$out" "^A7 $CONTROL_CASES assertions ran \\(floor $((CONTROL_CASES - 1))\\)"
  else
    fail "B-A7 control did not report a usable case count" "an integer > 1" "'$CONTROL_CASES'"
  fi
}

# ── Dispatch ─────────────────────────────────────────────────────────────────
echo "=== pr-fanout-ledger.test.sh ==="
[[ "$PARTS" == *A* ]] && run_part_a
[[ "$PARTS" == *B* ]] && run_part_b

# A7 — assertion-count floor, checked over a counter incremented at every
# call site and reported by a DIRECT echo + exit, never through fail(), so a
# neutered verdict machinery cannot disarm it (scripts/guard-vacuity-floor.test.sh
# builds its mutant from exactly the MIN_CASES + if block below, so those lines
# stay adjacent and the default stays a literal).
#
# Derivation: A0 admits >= A0_FLOOR (15) firing workflows; each ledgered row
# contributes 8 Part A cases (A-parse, A2, A3, A4, A4b, A4c, A5, A6) and the
# singletons (A0, A1) add 2 -> 15 x 8 + 2 = 122 for Part A alone. Part B: 17
# RED mutants (B1-B8, B6b, B6c, B6d, B6e, B6f, B7b, B-sym, B11, B12) x (landed +
# verdict) = 34, 3 must-PASS rows (B9, B9b, B10) x 2 = 6, plus B0, the B8
# direct-exit check and B-A7 x 3 = 5 -> 45; 122 + 45 = 167 for a full run.
# A8 (#14319) adds a fixed Part A minimum of 10 (3 exemption checks + 1
# precondition + 1 anti-vacuity + 3 fixed-job records + 2 named scope lines;
# 12 with 5 exemptions before #14320 retired two) -> 132 for Part A, and to
# Part B 11 child-run RED rows (B-A8-1..5, 7, 8, 10, 12-14) x 2 = 22, the B-A8-2
# exact-three count and the B-A8-5 shape check = 2, and 11 classify() unit rows
# x 1 (B-A8-6, 11, H2, H3, H5, H6, H7, H9-H12) = 11 -> 80; 132 + 80 = 212 for a
# full run. These are lower bounds, never the
# measured count (a legitimately deleted workflow must not redden A7).
# Measured on the 2026-09-14 tree (22 firing): 178 Part A + 45 Part B = 223 (the
# figure is read from the run, never hand-summed). A Part-A-only run
# (PR_FANOUT_PARTS=A) gets the Part A floor; children pass 0.
if [[ -z "${PR_FANOUT_MIN_CASES:-}" ]]; then
  if [[ "$PARTS" == *B* ]]; then PR_FANOUT_MIN_CASES=212; else PR_FANOUT_MIN_CASES=132; fi
fi
# The `:-212` default duplicates the full-run literal above on purpose: the
# meta-guard constructs its mutant from a LITERAL bound adjacent to the `if`
# below, and an env-only bound is unconstructible (measured: it dropped this
# suite into the uncovered set).
MIN_CASES="${PR_FANOUT_MIN_CASES:-212}"
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  echo "FAIL: only $CASES assertions ran (floor $MIN_CASES)" >&2
  exit 1
fi
echo "A7 $CASES assertions ran (floor $MIN_CASES)"
print_results
