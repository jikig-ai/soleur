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
# T4/T5 (#13445) pin the Actions event policy probe on the infra/github leg: its placement
# directly before the label step, its gating, its fold-in into every reporter `if:` and the
# Sentry `ok` branch (Guard 2 rows 9-10), and T5 EXECUTES its `run:` body against a fake script
# exiting 0/1/2/127 (row 13). Each variant was mutation-verified RED on a sandbox copy via
# TERRAFORM_DRIFT_WF. T4 also pins the policy issue's verdict-split titles, its fail-closed
# dedupe, and the close-on-recovery step, and carries an in-suite must-FAIL positive control
# (the extractor re-run on two mutants must emit >= 1 FAIL row each).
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
  # The fifth (#13445) is the Actions event policy probe's own issue filer.
  for step in \
    'Ensure infra-drift label exists' \
    'Create or update drift issue' \
    'Create or update Actions event policy issue' \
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

# ─── T4 (#13445): the Actions event policy probe — placement, gating and reporter fold-in ───
# Guard 2 rows 9 and 10 of the #13445 plan. Parsed with PyYAML, never `grep -A`: a reflowed
# multi-line `if:` defeats a line window. A probe whose failure does not reach a reporter
# reports `ok` (learning 2026-11-20), so each reporter `if:` is split on its TOP-LEVEL `||`
# and the full clause must be one whole disjunct — a substring check passes an `||` -> `&&`
# rewrite that makes the clause unable to fire on its own.
echo "T4: the actions_event_policy probe is placed, gated and folded into every reporter"
T4_TMP="$(mktemp -d)" || { echo "FATAL: T4 sandbox" >&2; exit 2; }
trap 'rm -rf "$T4_TMP"' EXIT
# The extractor is written to a file so the positive control below can re-run it on mutants.
cat > "$T4_TMP/t4.py" <<'PY'
import re, sys, yaml

wf, out = sys.argv[1], sys.argv[2]
steps = [s for s in (yaml.safe_load(open(wf))["jobs"]["drift-check"]["steps"] or []) if isinstance(s, dict)]
CLAUSE = "steps.actions_event_policy.outcome == 'failure'"
SENTRY_TERM = "(matrix.directory != 'infra/github' || steps.actions_event_policy.outcome == 'success')"
LABEL = "Ensure infra-drift label exists"
DRIFT_TITLE = "infra: Actions event policy drift (soleur-ai/soleur)"
UNVERIFIABLE_TITLE = "infra: Actions event policy check unavailable (soleur-ai/soleur)"
EITHER = 'select(.title == \\"${DRIFT_TITLE}\\" or .title == \\"${UNVERIFIABLE_TITLE}\\")'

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

probe = find(lambda s: s.get("id") == "actions_event_policy", "probe step (id actions_event_policy)")
mint = find(lambda s: s.get("id") == "actions_event_policy_token", "mint step (id actions_event_policy_token)")
label = find(lambda s: s.get("name") == LABEL, "label step")

if probe is not None:
    ps = steps[probe]
    if label is not None:
        emit(probe == label - 1, "(a) the probe sits DIRECTLY before '%s' (probe #%d, label #%d)" % (LABEL, probe, label))
    conj = split_top(norm(ps.get("if", "")), "&&")
    emit("always()" in conj, "(a) the probe's if: has always() as a top-level conjunct (got %r)" % ps.get("if"))
    emit(len(conj) == 2, "(a) the probe's if: has exactly 2 top-level conjuncts — an added `&& x` can disable it (got %d: %r)" % (len(conj), ps.get("if")))
    emit("matrix.directory == 'infra/github'" in conj, "(a) the probe's if: gates on matrix.directory == 'infra/github' (got %r)" % ps.get("if"))
    tm = ps.get("timeout-minutes")
    emit(isinstance(tm, int) and 0 < tm <= 5, "(b) the probe carries timeout-minutes (got %r)" % (tm,))
    emit("continue-on-error" not in ps, "(a) the probe is a bare failure (no continue-on-error)")
    run = str(ps.get("run", ""))
    joined = re.sub(r"[ \t]*\\\n\s*", " ", run)
    emit(re.search(r'(?m)^\s*env -i PATH="\$PATH" HOME="\$HOME" GH_TOKEN_FILE="\$tf" bash "\$\{GITHUB_WORKSPACE\}/scripts/apply-actions-event-policy\.sh" --check(\s|$)', joined) is not None,
         "(a) the probe's run: starts the script under `env -i` with only PATH, HOME and GH_TOKEN_FILE")
    emit(run.count("apply-actions-event-policy.sh") == 1, "(a) the probe's run: invokes the script exactly once (got %d)" % run.count("apply-actions-event-policy.sh"))
    emit("POLICY_TOKEN" not in re.sub(r"(?m)^\s*printf '%s' \"\$\{POLICY_TOKEN:-\}\" > \"\$tf\"\s*$", "", run),
         "(a) the token is read only by the builtin printf into the 0600 file, never on an argv")
    open(out + "/probe-run.sh", "w").write(run)
    if mint is not None:
        ms = steps[mint]
        w = ms.get("with") or {}
        emit(mint < probe, "(a) the mint step precedes the probe")
        emit("always()" in split_top(norm(ms.get("if", "")), "&&") and "matrix.directory == 'infra/github'" in split_top(norm(ms.get("if", "")), "&&"),
             "(a) the mint step's if: is always() && matrix.directory == 'infra/github' (got %r)" % ms.get("if"))
        mconj = split_top(norm(ms.get("if", "")), "&&")
        emit(len(mconj) == 2, "(a) the mint step's if: has exactly 2 top-level conjuncts (got %d: %r)" % (len(mconj), ms.get("if")))
        emit(ms.get("continue-on-error") is True, "(a) the mint step is continue-on-error (a failed mint becomes unverifiable in the probe)")
        emit(str(ms.get("uses")) == "./.github/actions/mint-infra-app-token" and "doppler-project" not in w
             and str(w.get("permissions")) == '{"administration":"read"}' and str(w.get("repositories")) == "soleur",
             "(a) the mint is the narrow shape: administration:read on soleur, no doppler-project")
        emit(str((ps.get("env") or {}).get("POLICY_TOKEN", "")).replace(" ", "") == "${{steps.actions_event_policy_token.outputs.token}}",
             "(a) the probe's POLICY_TOKEN is the mint step's token output")

# (b)/(d) the four reporters: always() plus the full clause as one top-level disjunct.
REPORTERS = [
    (lambda s: s.get("name") == LABEL, "label step"),
    (lambda s: s.get("id") == "actions_event_policy_issue" and s.get("name") == "Create or update Actions event policy issue", "policy-issue step"),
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
    emit(ok, "(b)/(d) %s if: is always() && (... || %s || ...) with the clause a whole top-level disjunct (got %r)" % (what, CLAUSE, cond))
    if probe is not None:
        emit(i > probe, "(b) %s runs AFTER the probe (a reporter before it reads an unset outcome)" % what)

pi = find(lambda s: s.get("id") == "actions_event_policy_issue", "policy-issue step (by id)")
if pi is not None:
    body = str(steps[pi].get("run", ""))
    cb = code(body)
    emit(steps[pi].get("continue-on-error") is True, "(c) the policy-issue step is continue-on-error (it must not skip the email)")
    emit(steps[pi].get("timeout-minutes") == 2, "(c) the policy-issue step carries timeout-minutes: 2 (got %r)" % (steps[pi].get("timeout-minutes"),))
    emit('DRIFT_TITLE="%s"' % DRIFT_TITLE in cb and 'UNVERIFIABLE_TITLE="%s"' % UNVERIFIABLE_TITLE in cb,
         "(c) the policy-issue step defines both exact titles in executable (comment-stripped) text")
    emit('TITLE="$DRIFT_TITLE"' in cb and 'TITLE="$UNVERIFIABLE_TITLE"' in cb,
         "(c) the policy-issue step picks its title by verdict (drift vs check unavailable)")
    emit(EITHER in cb, "(c) the policy-issue step dedupes on EITHER exact title (a verdict flip comments, never files a second issue)")
    emit(re.search(r"(?m)^\s*set -[a-z]*o pipefail\s*$", cb) is not None and "| head" not in cb,
         "(c) the dedupe query cannot be masked by a pipe: set -o pipefail, no `| head`")
    emit("::error::actions-event-policy: dedupe query failed" in cb,
         "(c) a failed dedupe query reports its own slug `actions-event-policy: dedupe query failed`")
    emit("terraform apply" not in body.lower(), "(c) the policy-issue text never says terraform apply")

# (f) close-on-recovery: a clean verdict closes either title; fail-open.
ci = find(lambda s: s.get("id") == "actions_event_policy_close", "policy-issue close step (id actions_event_policy_close)")
if ci is not None:
    cs = steps[ci]
    cconj = split_top(norm(cs.get("if", "")), "&&")
    emit(cconj == ["always()", "matrix.directory == 'infra/github'", "steps.actions_event_policy.outputs.verdict == 'clean'"],
         "(f) the close step's if: is exactly always() && matrix.directory == 'infra/github' && verdict == 'clean' (got %r)" % cs.get("if"))
    emit(cs.get("continue-on-error") is True and cs.get("timeout-minutes") == 2,
         "(f) the close step is continue-on-error with timeout-minutes: 2")
    cc = code(cs.get("run", ""))
    emit('DRIFT_TITLE="%s"' % DRIFT_TITLE in cc and 'UNVERIFIABLE_TITLE="%s"' % UNVERIFIABLE_TITLE in cc and EITHER in cc and "gh issue close" in cc,
         "(f) the close step closes open issues carrying either exact title")
    emit("::warning::" in cc and re.search(r"(?m)^\s*exit [1-9]", cc) is None,
         "(f) the close step is fail-open (::warning::, never a non-zero exit)")
    if probe is not None and pi is not None:
        emit(ci > pi > probe, "(f) the close step runs after the probe and the policy-issue filer")

# (b) the Sentry ok branch: the exact (infra/github → success) term is a top-level conjunct.
si = find(lambda s: s.get("name") == "Sentry check-in (final)", "Sentry check-in step")
if si is not None:
    status = norm((steps[si].get("with") or {}).get("status", ""))
    alts = split_top(status, "||")
    okb = split_top(alts[0], "&&") if len(alts) == 2 and alts[1] == "'error'" else []
    emit(bool(okb) and okb[-1] == "'ok'" and SENTRY_TERM in okb,
         "(b) the Sentry ok branch carries %s as a top-level conjunct (got %r)" % (SENTRY_TERM, status))
PY
if ! python3 -I "$T4_TMP/t4.py" "$WF" "$T4_TMP" > "$T4_TMP/t4.tsv"; then
  echo "FATAL: T4 extraction/parse failed" >&2
  exit 2
fi
t4_rows=0
while IFS=$'\t' read -r verdict msg; do
  t4_rows=$((t4_rows + 1))
  if [[ "$verdict" == PASS ]]; then pass "$msg"; else fail "$msg"; fi
done < "$T4_TMP/t4.tsv"
# The parser emits 37 rows on the live tree; a crash after the first few would otherwise pass quietly.
if [[ "$t4_rows" -lt 37 ]]; then
  fail "T4 emitted only $t4_rows rows (want >= 37) — a lookup failed or the parser stopped early"
fi

# Positive control (must-FAIL): the T4 extractor re-run on mutated copies of the workflow has
# to emit at least one FAIL row each, or the rows above could be passing vacuously.
#   m1: the probe/mint `if:` gains `&& false` (disables the probe; caught by the conjunct-count pin).
#   m2: the title assignments are commented out (caught only because the TITLE check strips comments).
t4_control() { # t4_control <name> <sed-expr>
  local name="$1" expr="$2" mdir="$T4_TMP/$1" nf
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
  if [[ "$nf" -lt 1 ]]; then
    printf 'FATAL: T4 control %s: the extractor emitted 0 FAIL rows on a mutated workflow, so T4 cannot see the defect\n' "$name" >&2
    exit 1
  fi
  pass "T4 control $name: the mutant yields $nf FAIL row(s)"
}
t4_control m1-if-and-false "s/^\(        if: always() && matrix\.directory == 'infra\/github'\)\$/\1 \&\& false/"
t4_control m2-title-commented 's/^\(          \)\(\(DRIFT\|UNVERIFIABLE\)_TITLE="infra: Actions event policy\)/\1# \2/'

# ─── T5 (#13445): EXECUTE the probe's run: body (Guard 2 row 13) ───
# The verdict is derived from the script's exit code alone, and the step must exit with that
# code: a body rewritten to end `exit 0` would turn drift into a green step and a skipped
# issue. Run under the runner's own shell flags against a fake script at
# $GITHUB_WORKSPACE/scripts/apply-actions-event-policy.sh.
echo "T5: the probe run: body mirrors the script's exit code and writes the verdict from it"
run_probe() { # run_probe <body-file> <fake-rc> -> sets PR_RC, PR_DIR
  local body="$1" frc="$2"
  PR_DIR="$T4_TMP/run-$(basename "$body")-$frc"
  mkdir -p "$PR_DIR/ws/scripts" "$PR_DIR/rt" "$PR_DIR/home" || { echo "FATAL: T5 dirs" >&2; exit 2; }
  : > "$PR_DIR/go"
  cat > "$PR_DIR/ws/scripts/apply-actions-event-policy.sh" <<FAKE
#!/usr/bin/env bash
{
  printf 'ARGS %s\n' "\$*"
  printf 'ENV %s\n' "\$(compgen -e | grep -vxE 'PWD|SHLVL|_|OLDPWD' | sort | tr '\n' ' ' | sed 's/ \$//')"
  printf 'MODE %s\n' "\$(stat -c %a "\$GH_TOKEN_FILE")"
  printf 'TOKEN %s\n' "\$(cat "\$GH_TOKEN_FILE")"
  printf 'TF %s\n' "\$GH_TOKEN_FILE"
} > "$PR_DIR/seen"
echo "actions-event-policy: fake report line"
exit $frc
FAKE
  ( env -i PATH="$PATH" HOME="$PR_DIR/home" RUNNER_TEMP="$PR_DIR/rt" GITHUB_OUTPUT="$PR_DIR/go" \
      GITHUB_WORKSPACE="$PR_DIR/ws" POLICY_TOKEN="synthetic-policy-token" T5_JOB_CANARY="must-not-reach-the-script" \
      bash --noprofile --norc -eo pipefail "$body" ) > "$PR_DIR/out" 2>&1
  PR_RC=$?
}
PROBE_RUN="$T4_TMP/probe-run.sh"
if [[ ! -s "$PROBE_RUN" ]] || ! grep -q 'apply-actions-event-policy.sh' "$PROBE_RUN"; then
  fail "T5: the probe's run: body was not extracted — nothing to execute"
else
  for pair in 0:clean 1:drift 2:unverifiable 127:unverifiable; do
    frc="${pair%%:*}"; want="${pair#*:}"
    run_probe "$PROBE_RUN" "$frc"
    got="$(sed -n 's/^verdict=//p' "$PR_DIR/go")"
    if [[ "$PR_RC" -eq "$frc" && "$got" == "$want" && "$(grep -c '^verdict=' "$PR_DIR/go")" -eq 1 ]]; then
      pass "(e) fake script rc=$frc -> step rc=$PR_RC, verdict=$got"
    else
      fail "(e) fake script rc=$frc -> step rc=$PR_RC (want $frc), verdict='$got' (want $want); output: $(tr '\n' ' ' < "$PR_DIR/out" | cut -c1-300)"
    fi
  done
  # The rc=1 run doubles as the env/token-file contract witness.
  run_probe "$PROBE_RUN" 1
  seen_env="$(sed -n 's/^ENV //p' "$PR_DIR/seen" 2>/dev/null)"
  seen_tf="$(sed -n 's/^TF //p' "$PR_DIR/seen" 2>/dev/null)"
  if [[ "$seen_env" == "GH_TOKEN_FILE HOME PATH" ]]; then
    pass "(e) the script sees exactly GH_TOKEN_FILE, HOME and PATH (env -i allowlist)"
  else
    fail "(e) the script saw env '$seen_env', want exactly 'GH_TOKEN_FILE HOME PATH' — the job env leaks into the probe"
  fi
  if [[ "$(sed -n 's/^MODE //p' "$PR_DIR/seen" 2>/dev/null)" == 600 && "$(sed -n 's/^TOKEN //p' "$PR_DIR/seen" 2>/dev/null)" == synthetic-policy-token ]]; then
    pass "(e) the token reaches the script through a mode-0600 file"
  else
    fail "(e) token file mode/content wrong: $(tr '\n' ' ' < "$PR_DIR/seen" 2>/dev/null)"
  fi
  if [[ -n "$seen_tf" && "$seen_tf" == "$PR_DIR/rt/"* && ! -e "$seen_tf" ]]; then
    pass "(e) the token file lives under RUNNER_TEMP and is gone after the step"
  else
    fail "(e) token file '$seen_tf' is not under RUNNER_TEMP or survived the step"
  fi
  if grep -qxF 'ARGS --check' "$PR_DIR/seen" 2>/dev/null && grep -qF 'actions-event-policy: fake report line' "$PR_DIR/rt/actions-event-policy.txt" 2>/dev/null; then
    pass "(e) the script runs with --check only and its report lands in RUNNER_TEMP/actions-event-policy.txt"
  else
    fail "(e) the script's argv or report file is wrong: $(tr '\n' ' ' < "$PR_DIR/seen" 2>/dev/null)"
  fi
  # Harness self-check: the rc assertion above must notice a body that ends `exit 0`.
  sed 's/^exit "\$rc"$/exit 0/' "$PROBE_RUN" > "$T4_TMP/probe-run-exit0.sh"
  if grep -qx 'exit 0' "$T4_TMP/probe-run-exit0.sh"; then
    run_probe "$T4_TMP/probe-run-exit0.sh" 1
    if [[ "$PR_RC" -ne 1 ]]; then
      pass "(e) harness: a body ending 'exit 0' is told apart (step rc=$PR_RC for a drift script)"
    else
      fail "(e) harness: a body ending 'exit 0' still produced rc=1 — the rc assertion cannot see the defect"
    fi
  else
    fail "(e) harness: the probe body no longer ends with the line 'exit \"\$rc\"', so the exit-0 mutant could not be built"
  fi
fi

echo ""
echo "=== Results: $PASS/$((PASS + FAIL)) passed, $FAIL failed ==="
# Anti-vacuity floor. Deleting the assertion calls above yields "0/0 passed, 0 failed" and exit
# 0, and test-all.sh reads only the exit code — so a suite that ran nothing is indistinguishable
# from one where everything passed. A FLOOR, not equality: adding a case must not edit this line
# (raised 6 -> 42 with the #13445 T4/T5 arms: 8 + 25 + 9; 42 -> 56 with the #13446 review
# arms: 8 + 37 T4 rows + 2 T4 positive controls + 9).
if [[ "$((PASS + FAIL))" -lt 56 ]]; then
  echo "FATAL: only $((PASS + FAIL)) assertions ran; expected >= 56. The suite did not execute what it claims to." >&2
  exit 1
fi
if [[ "$FAIL" -gt 0 ]]; then exit 1; fi
