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
# exiting 0/1/3/2/127 with contract-shaped reports (verdict, kinds=, annotation slug). T7'
# EXECUTES the CLA issue filer and close arm against an exact-argv fake gh that refuses anything
# unmodelled (every failure branch, and the body's first line per verdict and drift-kind set).
# T8' pins the recovery runbook anchor and the ship bullet the runbook quotes. Each Guard 2
# mutation row was verified RED on a sandbox copy via TERRAFORM_DRIFT_WF (and, for the T4'
# kinds-parity row, CLA_STARTUP_FAILURE_SCRIPT; for T8', CLA_RUNBOOK_README / CLA_READY_RUN_WAIT).
# T4' carries an in-suite must-FAIL positive control (the extractor re-run on a mutant must FAIL
# the row that pins the mutated property). (The sentry-leg suite's T6' is its E5 row.)
#
# Registration: auto-globbed by scripts/test-all.sh via plugins/soleur/test/*.test.sh — unlike
# scripts/*.test.sh, this directory needs no explicit run_suite line. Verified by running the
# runner and confirming this file appears in its log, not by assuming the glob.

set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
# TERRAFORM_DRIFT_WF points the suite at a sandbox copy (mutation checks).
WF="${TERRAFORM_DRIFT_WF:-$REPO_ROOT/.github/workflows/scheduled-terraform-drift.yml}"
# CLA_STARTUP_FAILURE_SCRIPT points the T4' kinds-parity row at a sandbox copy of the script.
CLA_SCRIPT="${CLA_STARTUP_FAILURE_SCRIPT:-$REPO_ROOT/scripts/cla-startup-failure-check.sh}"

PASS=0
FAIL=0
pass() { echo "  pass: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

# dispatch_tsv: read `PASS|FAIL<TAB>message` rows on stdin into pass()/fail(); the row count
# lands in TSV_ROWS. Runs in the current shell (stdin redirected, never piped) so the counters
# persist. T4' reads its extractor's output through it.
dispatch_tsv() {
  local verdict msg
  TSV_ROWS=0
  while IFS=$'\t' read -r verdict msg; do
    TSV_ROWS=$((TSV_ROWS + 1))
    if [[ "$verdict" == PASS ]]; then pass "$msg"; else fail "$msg"; fi
  done
}

# INSTRUMENT SELF-TEST (X0/X1). Each helper must move its own counter and only its own: a
# pass() that also bumps FAIL, or a fail() that bumps nothing, would leave every row below
# reporting a verdict the totals do not carry. The TSV dispatcher must count a synthetic FAIL
# row as a failure (a dispatcher that passed every row would make T4' vacuous). Reported
# through printf + exit, never through fail(), which is the thing under test.
{
  pass "X1 self-test (must pass)"
  fail "X0 self-test (must fail)"
} > /dev/null
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 ]]; then
  printf 'FATAL: instrument self-test: PASS=%s FAIL=%s after one pass() and one fail(), want 1/1\n' "$PASS" "$FAIL" >&2
  exit 2
fi
dispatch_tsv < <(printf 'FAIL\tX0 self-test: a synthetic FAIL TSV row (must fail)\n') > /dev/null
if [[ "$PASS" -ne 1 || "$FAIL" -ne 2 || "$TSV_ROWS" -ne 1 ]]; then
  printf 'FATAL: TSV dispatcher self-test: PASS=%s FAIL=%s rows=%s after one synthetic FAIL row, want 1/2/1\n' "$PASS" "$FAIL" "$TSV_ROWS" >&2
  exit 2
fi
PASS=0
FAIL=0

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

wf, out, script = sys.argv[1], sys.argv[2], sys.argv[3]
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
RUNBOOK = "https://github.com/jikig-ai/soleur/blob/main/infra/github/README.md#cla-startup-failure-recovery"
KINDS_EXPR = "steps.cla_startup_failure.outputs.kinds"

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
    emit(len(re.findall(r"(?m)^\s*printf 'kinds=%s\\n' \"\$kinds\" >> \"\$GITHUB_OUTPUT\"\s*$", cr)) == 1,
         "(a) the check step's run: writes `kinds=` to GITHUB_OUTPUT exactly once")
    emit(re.search(r"(?m)^\s*printf '::error::cla_startup_failure_%s: %s\\n' \"\$\{verdict//-/_\}\"", cr) is not None
         and "::error::cla-startup-failure-" not in cr,
         "(a) the check step's annotation slug is snake_case ::error::cla_startup_failure_<verdict with _>")
    # Kinds parity: the allowlist that filters `kinds=` must be exactly the set of drift kinds the
    # script prints (`drift ${p} <kind>:` and `drift %s <kind>:` forms). A kind added to the
    # script but not here would reach the issue and the email as `unclassified`.
    allow = re.findall(r'\[\[ " ([a-z ]+) " == \*" \$k "\* \]\]', cr)
    try:
        src = open(script).read()
    except OSError:
        src = ""
    skinds = set(re.findall(r"drift \$\{p\} ([a-z]+):", src)) | set(re.findall(r"drift %s ([a-z]+):", src))
    emit(len(allow) == 1 and allow[0].split() == ["disabled", "ongoing", "past", "skipped"] and skinds == set(allow[0].split()),
         "(a) kinds parity: the check's allowlist is exactly ' disabled ongoing past skipped ' and equals the drift kinds %s prints (allowlist %r, script kinds %r)"
         % (script.rsplit("/", 1)[-1], allow, sorted(skinds)))
    open(out + "/check-run.sh", "w").write(run)

# (a) token scope: the job-level permissions map, exactly; the checkout does not persist it.
perms = job.get("permissions")
emit(perms == {"contents": "read", "issues": "write", "actions": "read"},
     "(a) drift-check's job-level permissions are exactly {contents: read, issues: write, actions: read} (got %r)" % (perms,))
co = find(lambda s: str(s.get("uses", "")).startswith("actions/checkout@"), "drift-check checkout step")
if co is not None:
    emit((steps[co].get("with") or {}).get("persist-credentials") is False,
         "(a) the drift-check checkout sets persist-credentials: false (got with=%r)" % (steps[co].get("with"),))

# (b) the label step is bounded: a hung `gh label create` must not eat the job's 15 minutes.
if label is not None:
    ltm = steps[label].get("timeout-minutes")
    emit(ltm == 1 and not isinstance(ltm, bool), "(b) the label step carries timeout-minutes: 1 (got %r)" % (ltm,))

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
    emit(eenv.get("CLA_KINDS") == KINDS_EXPR, "(b) the email-prepare env carries CLA_KINDS from the check's kinds output (got %r)" % (eenv.get("CLA_KINDS"),))
    emit(" ongoing: " not in code(steps[em].get("run", "")),
         "(b) the email-prepare run: never re-greps the report for a drift kind (it reads CLA_KINDS)")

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
    emit(fenv.get("KINDS") == KINDS_EXPR and " ongoing: " not in cb,
         "(c) the filer reads KINDS from the check's kinds output and never re-greps the report (got KINDS=%r)" % (fenv.get("KINDS"),))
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
    emit(re.search(r'(?m)^\s*gh issue create --title "\$TITLE" --label "infra-drift" --label action-required --label priority/p1-high --milestone "Post-MVP / Later" --body-file "\$BODY" \\$', cb) is not None,
         "(c) the filer's create carries infra-drift, action-required and priority/p1-high and the Post-MVP / Later milestone")
    emit(re.search(r'(?m)^\s*gh issue edit "\$EXISTING" --add-label action-required --add-label priority/p1-high >/dev/null 2>&1 \|\| true\s*$', cb) is not None,
         "(c) the filer's comment path re-asserts action-required + priority/p1-high as a separate best-effort `|| true` call")
    steps_txt = re.search(r"(?ms)<<'CLA_STEPS'\n(.*?)^\s*CLA_STEPS\s*$", body)
    emit(steps_txt is not None and RUNBOOK in steps_txt.group(1) and "NEWEST run per workflow" in steps_txt.group(1)
         and "start at runbook step 0" in steps_txt.group(1),
         "(c) the filer's Next Steps say the report shows only the newest run, send no-evidence/unverifiable to runbook step 0 and point at the recovery runbook")
    emit("terraform apply" not in body.lower(), "(c) the filer's text never says terraform apply")
    open(out + "/filer-run.sh", "w").write(body)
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
    emit(cconj == ["always()", "matrix.directory == 'infra/github'", "steps.cla_startup_failure.outputs.verdict == 'clean'",
                   "steps.cla_startup_failure.outcome == 'success'"],
         "(f) the close arm's if: is exactly always() && matrix.directory == 'infra/github' && verdict == 'clean' && outcome == 'success' (got %r)" % xs.get("if"))
    emit(xs.get("continue-on-error") is True and xs.get("timeout-minutes") == 2,
         "(f) the close arm is continue-on-error with timeout-minutes: 2")
    cc = code(xs.get("run", ""))
    emit(re.search(r'(?m)^\s*TITLE="%s"\s*$' % re.escape(TITLE), cc) is not None and CLOSE_JQ in cc and "gh issue close" in cc,
         "(f) the close arm closes open issues carrying the exact title")
    emit("::warning::" in cc and re.search(r"(?m)^\s*exit [1-9]", cc) is None,
         "(f) the close arm is fail-open (::warning::, never a non-zero exit)")
    open(out + "/close-run.sh", "w").write(str(xs.get("run", "")))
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
              "POLICY_FAILED", "POLICY_VERDICT", "POLICY_MINT_OUTCOME", "POLICY_ISSUE_OUTCOME"):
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
if ! python3 -I "$T4_TMP/t4.py" "$WF" "$T4_TMP" "$CLA_SCRIPT" > "$T4_TMP/t4.tsv"; then
  echo "FATAL: T4' extraction/parse failed" >&2
  exit 2
fi
dispatch_tsv < "$T4_TMP/t4.tsv"
t4_rows="$TSV_ROWS"
# The parser emits 60 rows on the live tree (52 -> 59 with the #13526 review rows; 59 -> 60 with
# the kinds-parity row); a crash after the first few would otherwise pass quietly.
if [[ "$t4_rows" -lt 60 ]]; then
  fail "T4' emitted only $t4_rows rows (want >= 60) — a lookup failed or the parser stopped early"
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
  if ! python3 -I "$T4_TMP/t4.py" "$mdir/wf.yml" "$mdir" "$CLA_SCRIPT" > "$mdir/t4.tsv"; then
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
# to end `exit 0` would turn drift into a green step and a Sentry `ok`. `kinds=` is the ONE
# derivation from the report: unique drift kinds in first-appearance order. Run under the
# runner's own shell (`bash -e`, NO pipefail) against a fake script at
# $GITHUB_WORKSPACE/scripts/cla-startup-failure-check.sh that prints a contract-shaped report
# (scripts/cla-startup-failure-check.sh's finding-line prefixes; every value synthesized).
echo "T5': the check run: body maps the script's exit code to a verdict and fails on non-clean"
T5_REPO="t5-owner/t5-repo"
SHA_A="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
SHA_B="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
FX="$T4_TMP/fx"
mkdir -p "$FX" || { echo "FATAL: T5' fixtures" >&2; exit 2; }
: > "$FX/clean"
cat > "$FX/drift" <<FXEOF
cla-startup-failure: drift .github/workflows/cla.yml ongoing: newest completed pull_request_target run 101 at 2026-12-01T10:00:00Z head_sha $SHA_A concluded startup_failure (2 in 26h); clears when a newer completed run is not startup_failure
cla-startup-failure: drift .github/workflows/cla-evidence.yml past: 1 pull_request_target startup_failure in 26h; newest run 102 at 2026-12-01T09:00:00Z head_sha $SHA_B; ages out at 2026-12-02T11:00:00Z
cla-startup-failure: drift .github/workflows/cla.yml ongoing: newest completed pull_request_target run 103 at 2026-12-01T10:05:00Z head_sha $SHA_A concluded startup_failure (2 in 26h); clears when a newer completed run is not startup_failure
cla-startup-failure: drift .github/workflows/cla.yml past: 1 issue_comment startup_failure in 26h; newest run 104 at 2026-12-01T08:00:00Z head_sha $SHA_B; ages out at 2026-12-02T10:00:00Z
FXEOF
# Kind filter: a non-contract kind, an indented line and a non-drift line carrying ` ongoing: `
# contribute nothing; disabled then skipped keep their order.
cat > "$FX/drift2" <<FXEOF
cla-startup-failure: drift .github/workflows/cla-evidence.yml disabled: workflow state disabled_manually
cla-startup-failure: drift .github/workflows/cla.yml bogus: synthetic non-contract kind
  cla-startup-failure: drift .github/workflows/cla.yml ongoing: indented, not a finding line
cla-startup-failure: unverifiable .github/workflows/cla.yml: comment read failed http=503 ongoing: synthetic
cla-startup-failure: drift .github/workflows/cla.yml skipped: newest completed pull_request_target run 105 at 2026-12-01T10:00:00Z head_sha $SHA_A concluded skipped (a skipped required check counts as passing)
FXEOF
echo "CLA checks may not be running: no completed pull_request_target run for .github/workflows/cla.yml since never" > "$FX/noev"
echo "cla-startup-failure: unverifiable control: control read failed http=503" > "$FX/unv"
DRIFT_L1="$(head -1 "$FX/drift")"

run_check() { # run_check <body-file> <fake-rc> <fixture> [runner-temp] -> sets CR_RC, CR_DIR
  local body="$1" frc="$2" fx="$3" rt
  CR_DIR="$T4_TMP/run-$(basename "$body")-$frc-$(basename "$fx")-${4:+rtmissing}"
  rt="${4:-$CR_DIR/rt}"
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
cat "$fx"
echo "verdict=fake"
exit $frc
FAKE
  ( env -i PATH="$PATH" HOME="$CR_DIR/home" RUNNER_TEMP="$rt" GITHUB_OUTPUT="$CR_DIR/go" \
      GITHUB_WORKSPACE="$CR_DIR/ws" GITHUB_REPOSITORY="$T5_REPO" GH_TOKEN="synthetic-github-token" \
      bash --noprofile --norc -e "$body" ) > "$CR_DIR/out" 2>&1
  CR_RC=$?
}
go_val() { sed -n "s/^$1=//p" "$CR_DIR/go"; }
CHECK_RUN="$T4_TMP/check-run.sh"
if [[ ! -s "$CHECK_RUN" ]] || ! grep -q 'cla-startup-failure-check.sh' "$CHECK_RUN"; then
  fail "T5': the check step's run: body was not extracted — nothing to execute"
else
  # rc : fixture : verdict : step rc : kinds : exact annotation ('-' = none)
  T5_CASES=(
    "0|clean|clean|0||-"
    "1|drift|drift|1|ongoing,past|::error::cla_startup_failure_drift: ${DRIFT_L1#cla-startup-failure: }"
    "1|drift2|drift|1|disabled,skipped|::error::cla_startup_failure_drift: drift .github/workflows/cla-evidence.yml disabled: workflow state disabled_manually"
    "3|noev|no-evidence|1||::error::cla_startup_failure_no_evidence: $(cat "$FX/noev")"
    "2|unv|unverifiable|1||::error::cla_startup_failure_unverifiable: unverifiable control: control read failed http=503"
    "127|unv|unverifiable|1||::error::cla_startup_failure_unverifiable: unverifiable control: control read failed http=503"
  )
  for c in "${T5_CASES[@]}"; do
    IFS='|' read -r frc fx want wrc wkinds wann <<<"$c"
    run_check "$CHECK_RUN" "$frc" "$FX/$fx"
    got="$(go_val verdict)"
    nerr="$(grep -c '^::error::' "$CR_DIR/out")"
    if [[ "$wann" == - ]]; then
      ann_ok=$([[ "$nerr" -eq 0 ]] && echo 1 || echo 0)
    else
      ann_ok=$([[ "$nerr" -eq 1 ]] && grep -qxF -- "$wann" "$CR_DIR/out" && echo 1 || echo 0)
    fi
    if [[ "$CR_RC" -eq "$wrc" && "$got" == "$want" && "$(grep -c '^verdict=' "$CR_DIR/go")" -eq 1 && "$ann_ok" -eq 1 ]]; then
      pass "(e) fake script rc=$frc ($fx) -> step rc=$CR_RC, verdict=$got, annotation exactly as expected"
    else
      fail "(e) fake script rc=$frc ($fx) -> step rc=$CR_RC (want $wrc), verdict='$got' (want $want), annotation ok=$ann_ok (want '$wann'); output: $(tr '\n' ' ' < "$CR_DIR/out" | cut -c1-400)"
    fi
    if [[ "$(grep -c '^kinds=' "$CR_DIR/go")" -eq 1 && "$(go_val kinds)" == "$wkinds" ]]; then
      pass "(e) rc=$frc ($fx): kinds='$wkinds', written exactly once"
    else
      fail "(e) rc=$frc ($fx): kinds='$(go_val kinds | tr '\n' ' ')' x$(grep -c '^kinds=' "$CR_DIR/go"), want exactly one kinds='$wkinds'"
    fi
    if grep -qxF 'TOKEN set' "$CR_DIR/seen" 2>/dev/null && grep -qxF "REPO $T5_REPO" "$CR_DIR/seen" 2>/dev/null \
       && grep -qxF 'ARGS 0' "$CR_DIR/seen" 2>/dev/null; then
      pass "(e) rc=$frc ($fx): the script saw a non-empty GH_TOKEN, GH_REPO == GITHUB_REPOSITORY and no arguments"
    else
      fail "(e) rc=$frc ($fx): the script's env/argv contract is wrong: $(tr '\n' ' ' < "$CR_DIR/seen" 2>/dev/null)"
    fi
  done
  # The report lands where the filer and the email read it.
  run_check "$CHECK_RUN" 1 "$FX/drift"
  if cmp -s <(cat "$FX/drift"; echo "verdict=fake") "$CR_DIR/rt/cla-startup-failure.txt"; then
    pass "(e) the script's report lands verbatim in RUNNER_TEMP/cla-startup-failure.txt"
  else
    fail "(e) the script's report is not verbatim in RUNNER_TEMP/cla-startup-failure.txt"
  fi
  # Row 13: a report file that cannot be written is unverifiable, never drift (a failed
  # redirect exits 1, which is the drift code). A NON-EXISTENT path, not chmod 000, so the row
  # holds when CI runs as root.
  run_check "$CHECK_RUN" 1 "$FX/drift" "$T4_TMP/no-such-dir/rt"
  got="$(go_val verdict)"
  if [[ "$CR_RC" -eq 1 && "$got" == unverifiable && "$(go_val kinds)" == "" && ! -e "$CR_DIR/seen" ]] \
     && grep -qxF '::error::cla_startup_failure_unverifiable: see this step log and the infra-drift issue' "$CR_DIR/out"; then
    pass "(e) an unwritable report path -> verdict=unverifiable, empty kinds, step rc 1, the script never runs"
  else
    fail "(e) an unwritable report path -> step rc=$CR_RC, verdict='$got' (want unverifiable, rc 1, script not run); output: $(tr '\n' ' ' < "$CR_DIR/out" | cut -c1-300)"
  fi
  # Harness self-check: the rc assertion above must notice a body that ends `exit 0`.
  # shellcheck disable=SC2016 # literal workflow text: $step_rc is matched, not expanded
  if [[ "$(grep -cx 'exit "\$step_rc"' "$CHECK_RUN")" -eq 1 ]]; then
    sed 's/^exit "\$step_rc"$/exit 0/' "$CHECK_RUN" > "$T4_TMP/check-run-exit0.sh"
    run_check "$T4_TMP/check-run-exit0.sh" 1 "$FX/drift"
    if [[ "$CR_RC" -ne 1 ]]; then
      pass "(e) harness: a body ending 'exit 0' is told apart (step rc=$CR_RC for a drift script)"
    else
      fail "(e) harness: a body ending 'exit 0' still produced rc=1 — the rc assertion cannot see the defect"
    fi
  else
    fail "(e) harness: the check body does not carry exactly one line 'exit \"\$step_rc\"', so the exit-0 mutant could not be built"
  fi
fi

# ─── T7' (#13457): EXECUTE the CLA issue filer and the close arm against an exact-argv fake gh ───
# The structural rows above pin the text; these run it. The fake gh answers ONLY the argv
# vectors modelled below, compared whole (every argument, in order); anything else is logged
# as REFUSED and exits 99, so an added flag, a dropped label or a stray call is a failure, not
# a pass. Settings come from a conf file because the bodies run under `env -i`.
echo "T7': the CLA issue filer and close arm, executed against an exact-argv fake gh"
T7_TITLE="infra: CLA pull_request_target startup_failure check (jikig-ai/soleur)"
T7_RB="https://github.com/jikig-ai/soleur/blob/main/infra/github/README.md#cla-startup-failure-recovery"
T7_RUN_URL="https://github.example/o/r/actions/runs/4242"
mkdir -p "$T4_TMP/ghbin" || { echo "FATAL: T7' bin" >&2; exit 2; }
cat > "$T4_TMP/ghbin/gh" <<'GHEOF'
#!/usr/bin/env bash
. "$GH_FAKE_CONF"
got="$(printf '%s\x1f' "$@")"
printf 'ARGV%s\n' "$(printf ' %q' "$@")" >> "$GH_LOG"
case "$got" in
  "$X_LIST_FILER"|"$X_LIST_CLOSE") printf 'CALL list\n' >> "$GH_LOG"; [[ -z "$LIST_OUT" ]] || printf '%s\n' "$LIST_OUT"; exit "$LIST_RC" ;;
  "$X_CREATE") printf 'CALL create\n' >> "$GH_LOG"; cp "$BODY_PATH" "$GH_BODY_CAP"; exit "$CREATE_RC" ;;
  "$X_EDIT") printf 'CALL edit\n' >> "$GH_LOG"; exit "$EDIT_RC" ;;
  "$X_COMMENT") printf 'CALL comment\n' >> "$GH_LOG"; cp "$BODY_PATH" "$GH_BODY_CAP"; exit "$COMMENT_RC" ;;
  "$X_CLOSE") printf 'CALL close\n' >> "$GH_LOG"; exit "$CLOSE_RC" ;;
  *) printf 'REFUSED\n' >> "$GH_LOG"; echo "fake gh: unmodelled argv" >&2; exit 99 ;;
esac
GHEOF
chmod +x "$T4_TMP/ghbin/gh" || { echo "FATAL: T7' chmod" >&2; exit 2; }
joinv() { printf '%s\x1f' "$@"; }
# run_gh_step <body-file> <name> [KEY=VALUE ...]: conf overrides -> sets GS_RC, GS_DIR.
# The step's own env comes from T7_VERDICT / T7_KINDS / T7_REPORT, set as a prefix assignment on
# the call (`T7_VERDICT= run_gh_step ...`); unset means drift / ongoing,past / the drift fixture.
run_gh_step() {
  local body="$1" name="$2" kv
  shift 2
  GS_DIR="$T4_TMP/t7-$name"
  mkdir -p "$GS_DIR/rt" "$GS_DIR/home" || { echo "FATAL: T7' dirs" >&2; exit 2; }
  cp "${T7_REPORT:-$FX/drift}" "$GS_DIR/rt/cla-startup-failure.txt"
  : > "$GS_DIR/gh.log"
  {
    printf 'GH_LOG=%q\n' "$GS_DIR/gh.log"
    printf 'GH_BODY_CAP=%q\n' "$GS_DIR/body.md"
    printf 'BODY_PATH=%q\n' "$GS_DIR/rt/cla-startup-failure-issue.md"
    printf 'X_LIST_FILER=%q\n' "$(joinv issue list --label infra-drift --state open --limit 100 --json number,title \
      --jq "[.[] | select(.title == \"$T7_TITLE\")][0].number // empty")"
    printf 'X_LIST_CLOSE=%q\n' "$(joinv issue list --label infra-drift --state open --limit 100 --json number,title \
      --jq ".[] | select(.title == \"$T7_TITLE\") | .number")"
    printf 'X_CREATE=%q\n' "$(joinv issue create --title "$T7_TITLE" --label infra-drift --label action-required \
      --label priority/p1-high --milestone "Post-MVP / Later" --body-file "$GS_DIR/rt/cla-startup-failure-issue.md")"
    printf 'X_EDIT=%q\n' "$(joinv issue edit 42 --add-label action-required --add-label priority/p1-high)"
    printf 'X_COMMENT=%q\n' "$(joinv issue comment 42 --body-file "$GS_DIR/rt/cla-startup-failure-issue.md")"
    printf 'X_CLOSE=%q\n' "$(joinv issue close 42 --comment "No refused CLA start or skipped CLA run in the last 26h (verdict=clean, run $T7_RUN_URL). PRs blocked earlier may still lack cla-check/cla-evidence: see $T7_RB. If this issue reported skipped, audit PRs merged since the skip (runbook step 3) before treating it as resolved. Auto-closed.")"
    printf 'LIST_OUT=\nLIST_RC=0\nCREATE_RC=0\nEDIT_RC=0\nCOMMENT_RC=0\nCLOSE_RC=0\n'
    for kv in "$@"; do printf '%s=%q\n' "${kv%%=*}" "${kv#*=}"; done
  } > "$GS_DIR/conf" || { echo "FATAL: T7' conf" >&2; exit 2; }
  ( env -i PATH="$T4_TMP/ghbin:$PATH" HOME="$GS_DIR/home" RUNNER_TEMP="$GS_DIR/rt" GH_FAKE_CONF="$GS_DIR/conf" \
      GH_TOKEN=synthetic-github-token VERDICT="${T7_VERDICT-drift}" KINDS="${T7_KINDS-ongoing,past}" RUN_NUMBER=7 SERVER_URL=https://github.example \
      REPOSITORY=o/r RUN_ID=4242 RUN_URL="$T7_RUN_URL" \
      bash --noprofile --norc -e "$body" ) > "$GS_DIR/out" 2>&1
  GS_RC=$?
}
calls() { sed -n 's/^CALL //p' "$GS_DIR/gh.log" | tr '\n' ' ' | sed 's/ $//'; }
FILER_RUN="$T4_TMP/filer-run.sh"
CLOSE_RUN="$T4_TMP/close-run.sh"
# Harness: the fake refuses an argv it does not model (one dropped label), and logs it.
run_gh_step /dev/null harness
if ( GH_FAKE_CONF="$GS_DIR/conf" "$T4_TMP/ghbin/gh" issue create --title "$T7_TITLE" --label infra-drift \
       --milestone "Post-MVP / Later" --body-file "$GS_DIR/rt/cla-startup-failure-issue.md" ) 2>/dev/null; then
  fail "T7' harness: the fake gh accepted a create without action-required/priority labels"
elif grep -qx 'REFUSED' "$GS_DIR/gh.log" && ! grep -q '^CALL ' "$GS_DIR/gh.log"; then
  pass "T7' harness: the fake gh refuses and logs an unmodelled argv (a create missing two labels)"
else
  fail "T7' harness: the fake gh did not log its refusal: $(tr '\n' ' ' < "$GS_DIR/gh.log")"
fi
if [[ ! -s "$FILER_RUN" || ! -s "$CLOSE_RUN" ]]; then
  fail "T7': the filer or close-arm run: body was not extracted — nothing to execute"
else
  run_gh_step "$FILER_RUN" f1-create
  if [[ "$GS_RC" -eq 0 && "$(calls)" == "list create" ]] && ! grep -qx REFUSED "$GS_DIR/gh.log" \
     && grep -qxF 'CLA check drift (ongoing,past): contributor PRs may be waiting on a required CLA check that never ran.' "$GS_DIR/body.md" \
     && grep -qF "$T7_RB" "$GS_DIR/body.md" && grep -qF 'NEWEST run per workflow' "$GS_DIR/body.md" \
     && grep -qxF "$DRIFT_L1" "$GS_DIR/body.md"; then
    pass "(T7' F1) no open issue -> one create carrying infra-drift + action-required + priority/p1-high; body names the kinds, the report and the runbook"
  else
    fail "(T7' F1) no open issue: rc=$GS_RC calls='$(calls)' (want 'list create'); out: $(tr '\n' ' ' < "$GS_DIR/out" | cut -c1-300); log: $(tr '\n' ' ' < "$GS_DIR/gh.log" | cut -c1-400)"
  fi
  run_gh_step "$FILER_RUN" f2-comment LIST_OUT=42
  if [[ "$GS_RC" -eq 0 && "$(calls)" == "list edit comment" ]] && ! grep -qx REFUSED "$GS_DIR/gh.log" \
     && grep -qF 'Still failing as of ' "$GS_DIR/body.md" && ! grep -qF '## Next Steps' "$GS_DIR/body.md"; then
    pass "(T7' F2) an open issue -> label re-assert, then one comment (no create, no Next Steps)"
  else
    fail "(T7' F2) an open issue: rc=$GS_RC calls='$(calls)' (want 'list edit comment'); out: $(tr '\n' ' ' < "$GS_DIR/out" | cut -c1-300)"
  fi
  run_gh_step "$FILER_RUN" f2b-edit-fails LIST_OUT=42 EDIT_RC=1
  if [[ "$GS_RC" -eq 0 && "$(calls)" == "list edit comment" ]] && ! grep -q '^::error::' "$GS_DIR/out"; then
    pass "(T7' F2b) a failed label re-assert is best-effort: the comment still lands, step rc 0"
  else
    fail "(T7' F2b) a failed label re-assert: rc=$GS_RC calls='$(calls)' (want 'list edit comment', rc 0); out: $(tr '\n' ' ' < "$GS_DIR/out" | cut -c1-300)"
  fi
  run_gh_step "$FILER_RUN" f3-list-fails LIST_RC=1
  if [[ "$GS_RC" -eq 1 && "$(calls)" == "list" && "$(grep -c '^::error::' "$GS_DIR/out")" -eq 1 ]] \
     && grep -q '^::error::cla_startup_failure_issue_list_failed (gh exit 1)' "$GS_DIR/out"; then
    pass "(T7' F3) a failed dedupe list declines to file: ::error::cla_startup_failure_issue_list_failed, step rc 1, no create/comment"
  else
    fail "(T7' F3) a failed dedupe list: rc=$GS_RC calls='$(calls)' (want 'list', rc 1); out: $(tr '\n' ' ' < "$GS_DIR/out" | cut -c1-300)"
  fi
  run_gh_step "$CLOSE_RUN" c1-close LIST_OUT=42
  if [[ "$GS_RC" -eq 0 && "$(calls)" == "list close" ]] && ! grep -qx REFUSED "$GS_DIR/gh.log"; then
    pass "(T7' C1) the close arm closes the open issue with the no-refused-start + runbook comment, exactly"
  else
    fail "(T7' C1) close arm: rc=$GS_RC calls='$(calls)' (want 'list close'); out: $(tr '\n' ' ' < "$GS_DIR/out" | cut -c1-300); log: $(tr '\n' ' ' < "$GS_DIR/gh.log" | cut -c1-500)"
  fi
  run_gh_step "$CLOSE_RUN" c2-list-fails LIST_RC=1
  if [[ "$GS_RC" -eq 0 && "$(calls)" == "list" && "$(grep -c '^::warning::' "$GS_DIR/out")" -eq 1 ]] \
     && grep -q '^::warning::cla_startup_failure_close_list_failed: close-on-recovery query failed (gh exit 1)' "$GS_DIR/out" \
     && ! grep -q '^::error::' "$GS_DIR/out"; then
    pass "(T7' C2) a failed close-arm list is one ::warning::cla_startup_failure_close_list_failed and step rc 0 (fail-open), no close"
  else
    fail "(T7' C2) close-arm list fails: rc=$GS_RC calls='$(calls)' (want 'list', rc 0, ::warning::cla_startup_failure_close_list_failed); out: $(tr '\n' ' ' < "$GS_DIR/out" | cut -c1-300)"
  fi
  run_gh_step "$CLOSE_RUN" c3-close-fails LIST_OUT=42 CLOSE_RC=1
  if [[ "$GS_RC" -eq 0 && "$(calls)" == "list close" && "$(grep -c '^::warning::' "$GS_DIR/out")" -eq 1 ]] \
     && grep -q '^::warning::cla_startup_failure_close_failed: the check is clean but issue #42 could not be closed' "$GS_DIR/out" \
     && ! grep -q '^::error::' "$GS_DIR/out"; then
    pass "(T7' C3) a failed close is one ::warning::cla_startup_failure_close_failed and step rc 0 (fail-open)"
  else
    fail "(T7' C3) close fails: rc=$GS_RC calls='$(calls)' (want 'list close', rc 0, ::warning::cla_startup_failure_close_failed); out: $(tr '\n' ' ' < "$GS_DIR/out" | cut -c1-300)"
  fi

  # The two filer failure branches: each is step rc 1 with exactly one named ::error::.
  run_gh_step "$FILER_RUN" f4-create-fails CREATE_RC=1
  if [[ "$GS_RC" -eq 1 && "$(calls)" == "list create" && "$(grep -c '^::error::' "$GS_DIR/out")" -eq 1 ]] \
     && grep -q '^::error::cla_startup_failure_issue_create_failed ' "$GS_DIR/out"; then
    pass "(T7' F4) a failed create: step rc 1, exactly one ::error::cla_startup_failure_issue_create_failed"
  else
    fail "(T7' F4) a failed create: rc=$GS_RC calls='$(calls)' (want 'list create', rc 1, one create_failed ::error::); out: $(tr '\n' ' ' < "$GS_DIR/out" | cut -c1-300)"
  fi
  run_gh_step "$FILER_RUN" f5-comment-fails LIST_OUT=42 COMMENT_RC=1
  if [[ "$GS_RC" -eq 1 && "$(calls)" == "list edit comment" && "$(grep -c '^::error::' "$GS_DIR/out")" -eq 1 ]] \
     && grep -q '^::error::cla_startup_failure_issue_comment_failed ' "$GS_DIR/out"; then
    pass "(T7' F5) a failed comment: step rc 1, exactly one ::error::cla_startup_failure_issue_comment_failed"
  else
    fail "(T7' F5) a failed comment: rc=$GS_RC calls='$(calls)' (want 'list edit comment', rc 1, one comment_failed ::error::); out: $(tr '\n' ' ' < "$GS_DIR/out" | cut -c1-300)"
  fi

  # The body's first line per verdict and per drift-kind set (a new issue, so the full body).
  # t7_line1 <name> <want-first-line> <want-verdict> <description> (env via T7_* prefix)
  t7_line1() {
    local name="$1" want="$2" wverdict="$3" desc="$4" got
    run_gh_step "$FILER_RUN" "$name"
    got="$(head -1 "$GS_DIR/body.md" 2>/dev/null)"
    if [[ "$GS_RC" -eq 0 && "$(calls)" == "list create" && "$got" == "$want" ]] \
       && grep -qxF "**Verdict:** \`$wverdict\`" "$GS_DIR/body.md" && grep -qF 'start at runbook step 0' "$GS_DIR/body.md"; then
      pass "(T7' $name) $desc"
    else
      fail "(T7' $name) $desc: rc=$GS_RC calls='$(calls)'; first line '$got' (want '$want'); out: $(tr '\n' ' ' < "$GS_DIR/out" | cut -c1-200)"
    fi
  }
  T7_SKIP_TXT="A skipped CLA check counts as passing: unsigned PRs may have merged; audit PRs merged since the skip (runbook step 3)."
  T7_WAIT_TXT="contributor PRs may be waiting on a required CLA check that never ran."
  T7_VERDICT='' t7_line1 f6-empty-verdict \
    "The CLA startup_failure check could not read the run history (verdict unverifiable). This never means clean." unverifiable \
    "an empty VERDICT (the check died before writing one) files as unverifiable, never clean"
  T7_VERDICT=no-evidence T7_KINDS='' T7_REPORT="$FX/noev" t7_line1 f7-no-evidence "$(cat "$FX/noev")" no-evidence \
    "no-evidence: the first line is the report's 'CLA checks may not be running:' line"
  T7_KINDS=skipped t7_line1 f8-skipped-only "CLA check drift (skipped): $T7_SKIP_TXT" drift \
    "drift skipped only: the first line says unsigned PRs may have merged, never that PRs are waiting"
  T7_KINDS=ongoing,skipped t7_line1 f9-ongoing-skipped "CLA check drift (ongoing,skipped): $T7_WAIT_TXT $T7_SKIP_TXT" drift \
    "drift ongoing+skipped: the first line says both that PRs may be waiting and that unsigned PRs may have merged"
  T7_KINDS='' t7_line1 f10-empty-kinds "CLA check drift (unclassified): $T7_WAIT_TXT" drift \
    "drift with empty KINDS: the first line reads 'unclassified'"
fi

# ─── T8' (#13526): the recovery runbook anchor and the ship bullet it quotes ───
# The issue, the email and the close comment link #cla-startup-failure-recovery; the runbook's
# step 2 sends the reader to a ready-run-wait.md bullet by quoting its title. A renamed anchor
# or bullet breaks every one of those pointers silently.
echo "T8': the recovery runbook anchor exists once and the ship bullet it quotes exists"
T8_README="${CLA_RUNBOOK_README:-$REPO_ROOT/infra/github/README.md}"
T8_RRW="${CLA_READY_RUN_WAIT:-$REPO_ROOT/plugins/soleur/skills/ship/references/ready-run-wait.md}"
n_anchor="$(grep -cF '<a id="cla-startup-failure-recovery"></a>' "$T8_README" 2>/dev/null)"
if [[ "$n_anchor" == 1 ]]; then
  pass "(T8' A1) infra/github/README.md carries <a id=\"cla-startup-failure-recovery\"></a> exactly once"
else
  fail "(T8' A1) infra/github/README.md carries the cla-startup-failure-recovery anchor ${n_anchor:-0} times, want exactly 1"
fi
# shellcheck disable=SC2016 # literal Markdown backticks in the quoted bullet title
T8_BULLET='An absent `cla-check` or `cla-evidence` that hit `startup_failure`'
quoted="$(sed -n 's/.*the bullet "\*\*\(.*\)\*\*".*/\1/p' "$T8_README" 2>/dev/null | head -1)"
if [[ "$quoted" == "$T8_BULLET" ]] && grep -qF -- "- **${quoted}**" "$T8_RRW" 2>/dev/null; then
  pass "(T8' A2) the README's quoted bullet '$quoted' is a bullet title in ready-run-wait.md"
else
  fail "(T8' A2) the README quotes '${quoted:-<nothing>}' (want '$T8_BULLET'), and ready-run-wait.md must carry it as '- **...**'"
fi

echo ""
echo "=== Results: $PASS/$((PASS + FAIL)) passed, $FAIL failed ==="
# Anti-vacuity floor. Deleting the assertion calls above yields "0/0 passed, 0 failed" and exit
# 0, and test-all.sh reads only the exit code — so a suite that ran nothing is indistinguishable
# from one where everything passed. A FLOOR, not equality: adding a case must not edit this line
# (raised 6 -> 42 with the #13445 T4/T5 arms: 8 + 25 + 9; 42 -> 56 with the #13446 review
# arms: 8 + 37 T4 rows + 2 T4 positive controls + 9; 56 -> 74 with the #13457 T4'/T5' rewrite:
# 8 + 52 T4' rows + 1 T4' positive control + 13 T5' rows; 74 -> 96 with the #13526 review:
# 8 + 59 T4' rows + 1 T4' positive control + 21 T5' rows + 7 T7' rows; 96 -> 107 with the
# #13526 fix round 2: 8 + 60 T4' + 1 control + 21 T5' + 15 T7' + 2 T8').
if [[ "$((PASS + FAIL))" -lt 107 ]]; then
  echo "FATAL: only $((PASS + FAIL)) assertions ran; expected >= 107. The suite did not execute what it claims to." >&2
  exit 1
fi
if [[ "$FAIL" -gt 0 ]]; then exit 1; fi
