#!/usr/bin/env bash
# Pins the STEP ORDER of the drift-check job in .github/workflows/scheduled-terraform-drift.yml
# (#7071).
#
# WHY THIS FILE EXISTS. The defect it guards was an ORDERING defect, and nothing in the repo
# could see ordering. "Enforce token-drift result" originally sat immediately after the
# token-drift check, so its `exit 1` skipped the four reporting steps below it — the infra-drift
# label, the drift issue, the drift email body, and the drift email — because each carries a
# plain-expression `if:` and GitHub Actions gives those an implicit `success()`. A day with BOTH
# a stale Cloudflare token and real Terraform drift would have reported NEITHER: the step added
# to make token drift loud was darkening the channel it was added to.
#
# A co-presence grep ("the enforce step exists", "the email step exists") passes on the buggy
# version, which is why this asserts POSITION. And position alone is not enough either: an
# ordering-only guard passes a variant that drops `always()`, under which a failure in the issue
# filer would skip the enforce step. Both halves are asserted; each was mutation-verified RED on
# its own.
#
# T4'/T5' (#13457) pin the CLA pull_request_target startup_failure check on the infra/github
# leg, which replaced the admin-scoped Actions event policy probe of #13445: its placement
# directly before the label step, its gating, the job-level token scope and the checkout's
# persist-credentials, its fold-in into every reporter `if:` and the Sentry `ok` branch, its own
# issue filer (exact title, fail-closed dedupe) and close-on-recovery arm, and the absence of
# every piece of the removed probe. T5' EXECUTES the check's `run:` body against a fake script
# exiting 0/1/3/2/127. Each Guard 2 mutation row was verified RED on a sandbox copy via
# TERRAFORM_DRIFT_WF. T4' carries an in-suite must-FAIL positive control (the extractor re-run on
# a mutant must FAIL the row that pins the mutated property).
#
# Registration: auto-globbed by scripts/test-all.sh via plugins/soleur/test/*.test.sh — unlike
# scripts/*.test.sh, this directory needs no explicit run_suite line. Verified by running the
# runner and confirming this file appears in its log, not by assuming the glob.

set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
# TERRAFORM_DRIFT_WF points the suite at a sandbox copy (mutation checks).
WF="${TERRAFORM_DRIFT_WF:-$REPO_ROOT/.github/workflows/scheduled-terraform-drift.yml}"

PASS=0
FAIL=0
pass() { echo "  pass: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

[[ -f "$WF" ]] || { echo "FATAL: workflow not found at $WF" >&2; exit 2; }

# Extract a named job's block. Same shape as named_job_block() in
# reusable-release-caller-permissions.test.sh; duplicated rather than sourced because these
# suites are independently registered and a cross-file source makes one suite's failure look
# like the other's.
named_job_block() {
  local file="$1" job="$2"
  awk -v job="$job" '
    /^jobs:[[:space:]]*$/ { injobs = 1; next }
    !injobs { next }
    /^  [A-Za-z0-9_-]+:[[:space:]]*(#.*)?$/ {
      cur = $0; sub(/^  /, "", cur); sub(/:.*/, "", cur)
      inblock = (cur == job)
    }
    inblock { print }
  ' "$file"
}

BLOCK="$(named_job_block "$WF" drift-check)"
# Non-vacuity floor on the extraction itself. An awk change or a `jobs:` reshuffle that yields an
# empty block would otherwise make every index below -1 and every ordering assertion pass by
# comparing two absent things.
if [[ "$(wc -l <<<"$BLOCK")" -lt 50 ]]; then
  echo "FATAL: drift-check block extracted as $(wc -l <<<"$BLOCK") lines — the extractor is broken, so no assertion below means anything." >&2
  exit 2
fi

# step_index <step name> -> 1-based line number of its `- name:` line within the job block.
# Empty when absent, which every caller treats as a hard failure rather than as position 0.
step_index() {
  grep -n -F -- "      - name: $1" <<<"$BLOCK" | head -1 | cut -d: -f1
}

echo "=== scheduled-terraform-drift: drift-check step order ==="
echo ""

ENFORCE="$(step_index 'Enforce token-drift result')"
if [[ -z "$ENFORCE" ]]; then
  fail "the 'Enforce token-drift result' step is gone — this suite pins its POSITION, so its absence is a hard failure, not a skip"
else
  pass "found the enforce step"

  # The four steps whose channel the enforce step used to darken. Named individually rather
  # than counted: a count assertion passes when one is renamed away, and the whole point is
  # that each of these is a distinct operator-facing channel.
  # The fifth (#13457) is the CLA startup_failure check's own issue filer.
  for step in \
    'Ensure infra-drift label exists' \
    'Create or update drift issue' \
    'Create or update CLA startup_failure issue' \
    'Prepare email content' \
    'Email notification (drift/error)' \
    ; do
    idx="$(step_index "$step")"
    if [[ -z "$idx" ]]; then
      fail "reporting step '$step' not found — it is one of the reporters the enforce step must not skip; if it was deliberately removed, update this suite in the same commit"
    elif [[ "$idx" -lt "$ENFORCE" ]]; then
      pass "'$step' precedes the enforce step"
    else
      fail "'$step' sits AFTER the enforce step (line $idx vs $ENFORCE) — the enforce step's 'exit 1' will skip it via implicit success(), which is the #7071 defect"
    fi
  done
fi

# `always()` is the other half. Without it the enforce step inherits the implicit success() and
# is skipped exactly when an earlier reporting step failed — i.e. when the run is worst.
echo "T2: the enforce step's condition carries always()"
enforce_if="$(grep -A 3 -F -- '      - name: Enforce token-drift result' <<<"$BLOCK" | grep -E '^\s+if:' | head -1)"
if [[ -z "$enforce_if" ]]; then
  fail "could not read the enforce step's if: condition"
elif grep -qF 'always()' <<<"$enforce_if"; then
  pass "enforce step is gated on always()"
else
  fail "enforce step MUST be gated on always() — without it a failure in any reporting step above skips the enforcement entirely (got: ${enforce_if})"
fi

# The token-drift step's `if:` compares against a matrix value. A rename on either side silently
# disables the detector on every run — no email, no annotation, and the Sentry monitor still
# reports ok, so the failure is invisible.
echo "T3: the token-drift step's matrix guard names a real matrix directory"
td_if="$(grep -A 3 -F -- '      - name: Cloudflare token drift' <<<"$BLOCK" | grep -E '^\s+if:' | head -1)"
guard_dir="$(grep -oE "matrix\.directory == '[^']+'" <<<"$td_if" | sed "s/.*== '//; s/'//")"
if [[ -z "$guard_dir" ]]; then
  fail "could not extract the token-drift step's matrix.directory guard from: ${td_if:-<no if: found>}"
# EXACT line match, not a substring: the `apps/web-platform/infra/sentry` entry (#6612)
# shares the guarded root as a prefix, so `grep -F -- "- $guard_dir"` stayed green with the
# main-root entry deleted.
elif grep -qxE "[[:space:]]+- ${guard_dir//./\\.}[[:space:]]*" <<<"$BLOCK"; then
  pass "matrix guard '$guard_dir' appears in the job's matrix list"
else
  fail "token-drift step is gated on matrix.directory == '$guard_dir', which is NOT in this job's matrix list — the detector would never run and would fail silently"
fi


# ─── T4' (#13457): the CLA startup_failure check — placement, gating, token scope, reporters ───
# Guard 2 of the #13457 plan. Parsed with PyYAML, never `grep -A`: a reflowed multi-line `if:`
# defeats a line window. A check whose failure does not reach a reporter reports `ok` (learning
# 2026-11-20), so each reporter `if:` is split on its TOP-LEVEL `||` and the full clause must be
# one whole disjunct — a substring check passes an `!= 'success'` -> `== 'failure'` rewrite or an
# `||` -> `&&` rewrite that makes the clause unable to fire on its own. It also pins the removal
# of the admin-scoped Actions event policy probe it replaced (#13445): no App-token mint in this
# job, no live policy script invocation, no test clock set by the workflow.
echo "T4': the cla_startup_failure check is placed, gated, scoped and folded into every reporter"
T4_TMP="$(mktemp -d)" || { echo "FATAL: T4' sandbox" >&2; exit 2; }
trap 'rm -rf "$T4_TMP"' EXIT
# The extractor is written to a file so the positive control below can re-run it on a mutant.
cat > "$T4_TMP/t4.py" <<'PY'
import re, sys, yaml

wf, out = sys.argv[1], sys.argv[2]
RAW = open(wf).read()
doc = yaml.safe_load(RAW)
job = doc["jobs"]["drift-check"]
steps = [s for s in (job["steps"] or []) if isinstance(s, dict)]
CHECK_ID = "cla_startup_failure"
CHECK_NAME = "CLA pull_request_target startup_failure check"
ISSUE_ID = "cla_startup_failure_issue"
ISSUE_NAME = "Create or update CLA startup_failure issue"
CLOSE_ID = "cla_startup_failure_close"
CLOSE_NAME = "Close CLA startup_failure issue on recovery"
LABEL = "Ensure infra-drift label exists"
TITLE = "infra: CLA pull_request_target startup_failure check (jikig-ai/soleur)"
CLAUSE = "(matrix.directory == 'infra/github' && steps.cla_startup_failure.outcome != 'success')"
SENTRY_TERM = "(matrix.directory != 'infra/github' || steps.cla_startup_failure.outcome == 'success')"
INVOKE = 'GH_REPO="$GITHUB_REPOSITORY" bash "${GITHUB_WORKSPACE}/scripts/cla-startup-failure-check.sh"'
DEDUPE_JQ = '--jq "[.[] | select(.title == \\"${TITLE}\\")][0].number // empty"'
CLOSE_JQ = '--jq ".[] | select(.title == \\"${TITLE}\\") | .number"'

def code(run):
    """The run: text with whole-line shell comments removed: a commented-out line pins nothing."""
    return "\n".join(l for l in str(run).split("\n") if not l.lstrip().startswith("#"))

def emit(ok, msg):
    print("%s\t%s" % ("PASS" if ok else "FAIL", msg.replace("\t", " ").replace("\n", " ")))

def norm(e):
    e = re.sub(r"\s+", " ", str(e)).strip()
    if e.startswith("${{") and e.endswith("}}"):
        e = e[3:-2].strip()
    return e

def split_top(e, op):
    """Split on `op` at paren depth 0, outside '...' literals."""
    parts, depth, cur, i, q = [], 0, "", 0, False
    while i < len(e):
        c = e[i]
        if q:
            cur += c
            if c == "'":
                q = False
            i += 1
            continue
        if c == "'":
            q = True
        elif c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
        if depth == 0 and e.startswith(op, i):
            parts.append(cur.strip()); cur = ""; i += len(op); continue
        cur += c
        i += 1
    parts.append(cur.strip())
    return parts

def unparen(e):
    """Strip ONE pair of parens that encloses the whole expression."""
    e = e.strip()
    if e.startswith("(") and e.endswith(")"):
        depth = 0
        for i, c in enumerate(e):
            depth += (c == "(") - (c == ")")
            if depth == 0 and i < len(e) - 1:
                return e
        return e[1:-1].strip()
    return e

def find(pred, what):
    hits = [i for i, s in enumerate(steps) if pred(s)]
    if len(hits) != 1:
        emit(False, "%s: %d matching steps, want exactly 1" % (what, len(hits)))
        return None
    return hits[0]

# (a) lookups: by id AND by name, each exactly once, and the two name the same step.
chk = find(lambda s: s.get("id") == CHECK_ID, "check step (id %s)" % CHECK_ID)
chk_n = find(lambda s: s.get("name") == CHECK_NAME, "check step (name %r)" % CHECK_NAME)
label = find(lambda s: s.get("name") == LABEL, "label step")
if chk is not None and chk_n is not None:
    emit(chk == chk_n, "(a) the check step's id and name resolve to the same step")

# (a) the check step itself.
if chk is not None:
    cs = steps[chk]
    if label is not None:
        emit(chk == label - 1, "(a) the check sits DIRECTLY before '%s' (check #%d, label #%d)" % (LABEL, chk, label))
    conj = split_top(norm(cs.get("if", "")), "&&")
    emit("always()" in conj, "(a) the check step's if: has always() as a top-level conjunct (got %r)" % cs.get("if"))
    emit(len(conj) == 2, "(a) the check step's if: has exactly 2 top-level conjuncts — an added `&& x` can disable it (got %d: %r)" % (len(conj), cs.get("if")))
    emit("matrix.directory == 'infra/github'" in conj, "(a) the check step's if: gates on matrix.directory == 'infra/github' (got %r)" % cs.get("if"))
    tm = cs.get("timeout-minutes")
    emit(isinstance(tm, int) and not isinstance(tm, bool) and 0 < tm <= 5, "(a) the check step carries timeout-minutes in 1..5 (got %r)" % (tm,))
    emit("continue-on-error" not in cs, "(a) the check step is a bare failure (no continue-on-error)")
    env = {k: norm(v).replace(" ", "") for k, v in (cs.get("env") or {}).items()}
    emit(env == {"GH_TOKEN": "github.token"}, "(a) the check step's env: is exactly {GH_TOKEN: ${{ github.token }}} (got %r)" % (cs.get("env"),))
    run = str(cs.get("run", ""))
    cr = code(run)
    emit(cr.count(INVOKE) == 1 and cr.count("cla-startup-failure-check.sh") == 1,
         "(a) the check step's run: invokes the script exactly once as %s" % INVOKE)
    emit(re.search(r"(?<!\|)\|(?!\|)", cr) is None, "(a) the check step's run: has no pipe (it runs as bash -e without pipefail)")
    emit(len(re.findall(r'(?m)^\s*exit "\$step_rc"\s*$', cr)) == 1 and len(re.findall(r"(?m)^\s*exit\b", cr)) == 1,
         "(a) the check step's run: has exactly one exit line, `exit \"$step_rc\"`")
    open(out + "/check-run.sh", "w").write(run)

# (a) token scope: the job-level permissions map, exactly; the checkout does not persist it.
perms = job.get("permissions")
emit(perms == {"contents": "read", "issues": "write", "actions": "read"},
     "(a) drift-check's job-level permissions are exactly {contents: read, issues: write, actions: read} (got %r)" % (perms,))
co = find(lambda s: str(s.get("uses", "")).startswith("actions/checkout@"), "drift-check checkout step")
if co is not None:
    emit((steps[co].get("with") or {}).get("persist-credentials") is False,
         "(a) the drift-check checkout sets persist-credentials: false (got with=%r)" % (steps[co].get("with"),))

# (b) the three reporters: always() plus the full clause as one top-level disjunct.
REPORTERS = [
    (lambda s: s.get("name") == LABEL, "label step"),
    (lambda s: s.get("id") == "email" and s.get("name") == "Prepare email content", "email-prepare step"),
    (lambda s: s.get("name") == "Email notification (drift/error)", "email step"),
]
for pred, what in REPORTERS:
    i = find(pred, what)
    if i is None:
        continue
    cond = norm(steps[i].get("if", ""))
    conj = split_top(cond, "&&")
    ok = len(conj) == 2 and conj[0] == "always()" and CLAUSE in split_top(unparen(conj[1]), "||")
    emit(ok, "(b) %s if: is always() && (... || %s || ...) with the clause a whole top-level disjunct (got %r)" % (what, CLAUSE, cond))
    if chk is not None:
        emit(i > chk, "(b) %s runs AFTER the check (a reporter before it reads an unset outcome)" % what)

# (b) the email step reads the CLA outcome through its env.
em = find(lambda s: s.get("id") == "email", "email-prepare step (by id)")
if em is not None:
    eenv = {k: norm(v) for k, v in (steps[em].get("env") or {}).items()}
    emit(eenv.get("CLA_FAILED") == "matrix.directory == 'infra/github' && steps.cla_startup_failure.outcome != 'success'"
         and eenv.get("CLA_VERDICT") == "steps.cla_startup_failure.outputs.verdict"
         and eenv.get("CLA_ISSUE_OUTCOME") == "steps.cla_startup_failure_issue.outcome",
         "(b) the email-prepare env carries CLA_FAILED, CLA_VERDICT and CLA_ISSUE_OUTCOME from the check and its filer (got %r)"
         % ({k: v for k, v in eenv.items() if k.startswith("CLA_")},))

# (c) the CLA issue filer.
fi_ = find(lambda s: s.get("id") == ISSUE_ID, "CLA issue filer (id %s)" % ISSUE_ID)
fi_n = find(lambda s: s.get("name") == ISSUE_NAME, "CLA issue filer (name %r)" % ISSUE_NAME)
if fi_ is not None and fi_n is not None:
    emit(fi_ == fi_n, "(c) the filer's id and name resolve to the same step")
if fi_ is not None:
    fs = steps[fi_]
    body = str(fs.get("run", ""))
    cb = code(body)
    fconj = split_top(norm(fs.get("if", "")), "&&")
    emit(fconj == ["always()", "matrix.directory == 'infra/github'", "steps.cla_startup_failure.outcome != 'success'"],
         "(c) the filer's if: is exactly always() && matrix.directory == 'infra/github' && steps.cla_startup_failure.outcome != 'success' (got %r)" % fs.get("if"))
    emit(fs.get("continue-on-error") is True, "(c) the filer is continue-on-error (it must not skip the email)")
    emit(fs.get("timeout-minutes") == 2, "(c) the filer carries timeout-minutes: 2 (got %r)" % (fs.get("timeout-minutes"),))
    fenv = {k: norm(v).replace(" ", "") for k, v in (fs.get("env") or {}).items()}
    emit(fenv.get("GH_TOKEN") == "github.token" and fenv.get("VERDICT") == "steps.cla_startup_failure.outputs.verdict",
         "(c) the filer's env carries GH_TOKEN from github.token and VERDICT from the check step")
    emit(re.search(r'(?m)^\s*TITLE="%s"\s*$' % re.escape(TITLE), cb) is not None,
         "(c) the filer defines the exact title in executable (comment-stripped) text")
    emit(DEDUPE_JQ in cb and "LIST_RC=$?" in cb and "--limit 100" in cb,
         "(c) the filer dedupes on the exact title (--limit 100, `|| LIST_RC=$?`)")
    emit(re.search(r"(?m)^\s*set -[a-z]*o pipefail\s*$", cb) is not None and "| head" not in cb,
         "(c) the dedupe query cannot be masked by a pipe: set -o pipefail, no `| head`")
    lines = body.split("\n")
    ex = [i for i, l in enumerate(lines) if "EXISTING=$(" in l]
    emit(len(ex) == 1 and any("# dedupe: fail-closed" in l for l in lines[max(0, ex[0] - 2):ex[0]]),
         "(c) the raw `# dedupe: fail-closed` marker sits within 2 lines above the filer's single `EXISTING=$(`")
    emit(all(s in cb for s in ("::error::cla_startup_failure_issue_list_failed", "::error::cla_startup_failure_issue_create_failed",
                               "::error::cla_startup_failure_issue_comment_failed")),
         "(c) each failed issue operation reports its own cla_startup_failure_issue_*_failed slug")
    emit('--label "infra-drift"' in cb and '--milestone "Post-MVP / Later"' in cb,
         "(c) the filer files under the infra-drift label and the Post-MVP / Later milestone")
    emit("terraform apply" not in body.lower(), "(c) the filer's text never says terraform apply")
    if chk is not None:
        emit(fi_ > chk, "(c) the filer runs AFTER the check")
    if em is not None:
        emit(fi_ < em, "(c) the filer runs BEFORE the email-prepare step (which reads its outcome)")

# (f) close-on-recovery: a clean verdict closes the exact title; fail-open.
ci = find(lambda s: s.get("id") == CLOSE_ID, "close arm (id %s)" % CLOSE_ID)
ci_n = find(lambda s: s.get("name") == CLOSE_NAME, "close arm (name %r)" % CLOSE_NAME)
if ci is not None and ci_n is not None:
    emit(ci == ci_n, "(f) the close arm's id and name resolve to the same step")
if ci is not None:
    xs = steps[ci]
    cconj = split_top(norm(xs.get("if", "")), "&&")
    emit(cconj == ["always()", "matrix.directory == 'infra/github'", "steps.cla_startup_failure.outputs.verdict == 'clean'"],
         "(f) the close arm's if: is exactly always() && matrix.directory == 'infra/github' && verdict == 'clean' (got %r)" % xs.get("if"))
    emit(xs.get("continue-on-error") is True and xs.get("timeout-minutes") == 2,
         "(f) the close arm is continue-on-error with timeout-minutes: 2")
    cc = code(xs.get("run", ""))
    emit(re.search(r'(?m)^\s*TITLE="%s"\s*$' % re.escape(TITLE), cc) is not None and CLOSE_JQ in cc and "gh issue close" in cc,
         "(f) the close arm closes open issues carrying the exact title")
    emit("::warning::" in cc and re.search(r"(?m)^\s*exit [1-9]", cc) is None,
         "(f) the close arm is fail-open (::warning::, never a non-zero exit)")
    if fi_ is not None:
        emit(ci > fi_, "(f) the close arm runs after the filer")

# (b) the Sentry ok branch: the exact (infra/github → success) term is a top-level conjunct.
si = find(lambda s: s.get("name") == "Sentry check-in (final)", "Sentry check-in step")
if si is not None:
    status = norm((steps[si].get("with") or {}).get("status", ""))
    alts = split_top(status, "||")
    okb = split_top(alts[0], "&&") if len(alts) == 2 and alts[1] == "'error'" else []
    emit(bool(okb) and okb[-1] == "'ok'" and SENTRY_TERM in okb,
         "(b) the Sentry ok branch carries %s as a top-level conjunct (got %r)" % (SENTRY_TERM, status))

# (g) absence pins: the removed probe stays removed (comment-stripped workflow text).
CODE = code(RAW)
for ident in ("actions_event_policy_token", "actions_event_policy", "actions_event_policy_issue", "actions_event_policy_close",
              "POLICY_FAILED", "POLICY_VERDICT", "POLICY_MINT_OUTCOME", "POLICY_ISSUE_OUTCOME", "CLA_CHECK_NOW_FOR_TEST"):
    emit(re.search(r"(?<![A-Za-z0-9_])%s(?![A-Za-z0-9_])" % ident, CODE) is None,
         "(g) `%s` is absent from the workflow's executable text" % ident)
emit(not any("mint-infra-app-token" in str(s.get("uses", "")) for s in steps),
     "(g) drift-check mints no App token (no mint-infra-app-token step)")

def strip_cla_steps(run):
    """Drop the filer's quoted CLA_STEPS heredoc body: text there is remedy prose, not a command."""
    return re.sub(r"(?ms)<<'CLA_STEPS'\n.*?^\s*CLA_STEPS\s*$", "<<'CLA_STEPS'", run)

hits = []
for jname, j in (doc.get("jobs") or {}).items():
    for s in (j.get("steps") or []):
        if isinstance(s, dict) and "run" in s and "apply-actions-event-policy.sh" in code(strip_cla_steps(str(s["run"]))):
            hits.append("%s::%s" % (jname, s.get("id") or s.get("name")))
emit(not hits, "(g) no run: body in the workflow names scripts/apply-actions-event-policy.sh outside the filer's quoted CLA_STEPS text (got %r)" % hits)
PY
if ! python3 -I "$T4_TMP/t4.py" "$WF" "$T4_TMP" > "$T4_TMP/t4.tsv"; then
  echo "FATAL: T4' extraction/parse failed" >&2
  exit 2
fi
t4_rows=0
while IFS=$'\t' read -r verdict msg; do
  t4_rows=$((t4_rows + 1))
  if [[ "$verdict" == PASS ]]; then pass "$msg"; else fail "$msg"; fi
done < "$T4_TMP/t4.tsv"
# The parser emits 52 rows on the live tree; a crash after the first few would otherwise pass quietly.
if [[ "$t4_rows" -lt 52 ]]; then
  fail "T4' emitted only $t4_rows rows (want >= 52) — a lookup failed or the parser stopped early"
fi

# Positive control (must-FAIL): the T4' extractor re-run on a mutated copy of the workflow has
# to emit a FAIL on the row that pins the mutated property, or the rows above could be passing
# vacuously.
#   m1: the check step's `if:` gains `&& false` (disables the check; caught by the conjunct-count
#       pin). The sed is scoped to the `id: cla_startup_failure` block so it cannot land on a
#       sibling step's identical `if:` and pass for the wrong reason.
t4_control() { # t4_control <name> <sed-expr> <fixed substring of the FAIL row it must produce>
  local name="$1" expr="$2" want="$3" mdir="$T4_TMP/$1" nf
  mkdir -p "$mdir" || { printf 'FATAL: T4 control %s: sandbox\n' "$name" >&2; exit 2; }
  sed -e "$expr" "$WF" > "$mdir/wf.yml"
  if cmp -s "$WF" "$mdir/wf.yml"; then
    printf 'FATAL: T4 control %s: the mutation matched nothing in %s, so the control is vacuous\n' "$name" "$WF" >&2
    exit 1
  fi
  if ! python3 -I "$T4_TMP/t4.py" "$mdir/wf.yml" "$mdir" > "$mdir/t4.tsv"; then
    printf 'FATAL: T4 control %s: the extractor crashed on the mutant\n' "$name" >&2
    exit 1
  fi
  nf="$(grep -c '^FAIL' "$mdir/t4.tsv")"
  if [[ "$(grep '^FAIL' "$mdir/t4.tsv" | grep -cF -- "$want")" -lt 1 ]]; then
    printf 'FATAL: T4 control %s: the mutant yielded %s FAIL row(s) but none on "%s", so T4'"'"' cannot see the defect\n' "$name" "$nf" "$want" >&2
    exit 1
  fi
  pass "T4' control $name: the mutant yields $nf FAIL row(s), including the '$want' row"
}
t4_control m1-if-and-false \
  "/^        id: cla_startup_failure\$/,/^      - name:/ s/^\(        if: always() && matrix\.directory == 'infra\/github'\)\$/\1 \&\& false/" \
  "the check step's if: has exactly 2 top-level conjuncts"

# ─── T5' (#13457): EXECUTE the check step's run: body (Guard 2 rows 6-8, 13; P1) ───
# The verdict is derived from the script's exit code alone (0 clean, 1 drift, 3 no-evidence,
# anything else unverifiable), and every non-clean verdict must fail the step: a body rewritten
# to end `exit 0` would turn drift into a green step and a Sentry `ok`. Run under the runner's
# own shell (`bash -e`, NO pipefail) against a fake script at
# $GITHUB_WORKSPACE/scripts/cla-startup-failure-check.sh.
echo "T5': the check run: body maps the script's exit code to a verdict and fails on non-clean"
T5_REPO="t5-owner/t5-repo"
run_check() { # run_check <body-file> <fake-rc> [runner-temp] -> sets CR_RC, CR_DIR
  local body="$1" frc="$2" rt
  CR_DIR="$T4_TMP/run-$(basename "$body")-$frc-${3:+rtmissing}"
  rt="${3:-$CR_DIR/rt}"
  mkdir -p "$CR_DIR/ws/scripts" "$CR_DIR/rt" "$CR_DIR/home" || { echo "FATAL: T5' dirs" >&2; exit 2; }
  : > "$CR_DIR/go"
  cat > "$CR_DIR/ws/scripts/cla-startup-failure-check.sh" <<FAKE
#!/usr/bin/env bash
# Records what the wrapper handed it; the rows below assert on this file.
{
  if [[ -n "\${GH_TOKEN:-}" ]]; then echo 'TOKEN set'; else echo 'TOKEN empty'; fi
  printf 'REPO %s\n' "\${GH_REPO:-}"
  printf 'ARGS %s\n' "\$#"
} > "$CR_DIR/seen"
echo "cla-startup-failure: fake finding rc=$frc"
echo "verdict=fake"
exit $frc
FAKE
  ( env -i PATH="$PATH" HOME="$CR_DIR/home" RUNNER_TEMP="$rt" GITHUB_OUTPUT="$CR_DIR/go" \
      GITHUB_WORKSPACE="$CR_DIR/ws" GITHUB_REPOSITORY="$T5_REPO" GH_TOKEN="synthetic-github-token" \
      bash --noprofile --norc -e "$body" ) > "$CR_DIR/out" 2>&1
  CR_RC=$?
}
CHECK_RUN="$T4_TMP/check-run.sh"
if [[ ! -s "$CHECK_RUN" ]] || ! grep -q 'cla-startup-failure-check.sh' "$CHECK_RUN"; then
  fail "T5': the check step's run: body was not extracted — nothing to execute"
else
  for triple in 0:clean:0 1:drift:1 3:no-evidence:1 2:unverifiable:1 127:unverifiable:1; do
    IFS=: read -r frc want wrc <<<"$triple"
    run_check "$CHECK_RUN" "$frc"
    got="$(sed -n 's/^verdict=//p' "$CR_DIR/go")"
    nerr="$(grep -c '^::error::' "$CR_DIR/out")"
    if [[ "$want" == clean ]]; then
      ann_ok=$([[ "$nerr" -eq 0 ]] && echo 1 || echo 0)
    else
      ann_ok=$([[ "$nerr" -eq 1 ]] && grep -qxF "::error::cla-startup-failure-${want}: cla-startup-failure: fake finding rc=$frc" "$CR_DIR/out" && echo 1 || echo 0)
    fi
    if [[ "$CR_RC" -eq "$wrc" && "$got" == "$want" && "$(grep -c '^verdict=' "$CR_DIR/go")" -eq 1 && "$ann_ok" -eq 1 ]]; then
      pass "(e) fake script rc=$frc -> step rc=$CR_RC, verdict=$got, annotation as expected"
    else
      fail "(e) fake script rc=$frc -> step rc=$CR_RC (want $wrc), verdict='$got' (want $want), annotation ok=$ann_ok; output: $(tr '\n' ' ' < "$CR_DIR/out" | cut -c1-300)"
    fi
    if grep -qxF 'TOKEN set' "$CR_DIR/seen" 2>/dev/null && grep -qxF "REPO $T5_REPO" "$CR_DIR/seen" 2>/dev/null \
       && grep -qxF 'ARGS 0' "$CR_DIR/seen" 2>/dev/null; then
      pass "(e) rc=$frc: the script saw a non-empty GH_TOKEN, GH_REPO == GITHUB_REPOSITORY and no arguments"
    else
      fail "(e) rc=$frc: the script's env/argv contract is wrong: $(tr '\n' ' ' < "$CR_DIR/seen" 2>/dev/null)"
    fi
  done
  # The report lands where the filer and the email read it.
  run_check "$CHECK_RUN" 1
  if grep -qxF 'cla-startup-failure: fake finding rc=1' "$CR_DIR/rt/cla-startup-failure.txt" 2>/dev/null; then
    pass "(e) the script's report lands in RUNNER_TEMP/cla-startup-failure.txt"
  else
    fail "(e) the script's report is not in RUNNER_TEMP/cla-startup-failure.txt"
  fi
  # Row 13: a report file that cannot be written is unverifiable, never drift (a failed
  # redirect exits 1, which is the drift code). A NON-EXISTENT path, not chmod 000, so the row
  # holds when CI runs as root.
  run_check "$CHECK_RUN" 1 "$T4_TMP/no-such-dir/rt"
  got="$(sed -n 's/^verdict=//p' "$CR_DIR/go")"
  if [[ "$CR_RC" -eq 1 && "$got" == unverifiable && ! -e "$CR_DIR/seen" ]] && grep -q '^::error::cla-startup-failure-unverifiable: ' "$CR_DIR/out"; then
    pass "(e) an unwritable report path -> verdict=unverifiable, step rc 1, the script never runs"
  else
    fail "(e) an unwritable report path -> step rc=$CR_RC, verdict='$got' (want unverifiable, rc 1, script not run); output: $(tr '\n' ' ' < "$CR_DIR/out" | cut -c1-300)"
  fi
  # Harness self-check: the rc assertion above must notice a body that ends `exit 0`.
  if [[ "$(grep -cx 'exit "\$step_rc"' "$CHECK_RUN")" -eq 1 ]]; then
    sed 's/^exit "\$step_rc"$/exit 0/' "$CHECK_RUN" > "$T4_TMP/check-run-exit0.sh"
    run_check "$T4_TMP/check-run-exit0.sh" 1
    if [[ "$CR_RC" -ne 1 ]]; then
      pass "(e) harness: a body ending 'exit 0' is told apart (step rc=$CR_RC for a drift script)"
    else
      fail "(e) harness: a body ending 'exit 0' still produced rc=1 — the rc assertion cannot see the defect"
    fi
  else
    fail "(e) harness: the check body does not carry exactly one line 'exit \"\$step_rc\"', so the exit-0 mutant could not be built"
  fi
fi

echo ""
echo "=== Results: $PASS/$((PASS + FAIL)) passed, $FAIL failed ==="
# Anti-vacuity floor. Deleting the assertion calls above yields "0/0 passed, 0 failed" and exit
# 0, and test-all.sh reads only the exit code — so a suite that ran nothing is indistinguishable
# from one where everything passed. A FLOOR, not equality: adding a case must not edit this line
# (raised 6 -> 42 with the #13445 T4/T5 arms: 8 + 25 + 9; 42 -> 56 with the #13446 review
# arms: 8 + 37 T4 rows + 2 T4 positive controls + 9; 56 -> 74 with the #13457 T4'/T5' rewrite:
# 8 + 52 T4' rows + 1 T4' positive control + 13 T5' rows).
if [[ "$((PASS + FAIL))" -lt 74 ]]; then
  echo "FATAL: only $((PASS + FAIL)) assertions ran; expected >= 74. The suite did not execute what it claims to." >&2
  exit 1
fi
if [[ "$FAIL" -gt 0 ]]; then exit 1; fi
