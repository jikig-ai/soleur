#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# ci-path-gating — pins the in-job/detect gating added by #8897 (CI efficiency
# item 3) to the properties that make it safe.
#
# WHAT THIS EXISTS TO CATCH. The gated surfaces are advisory or required checks
# whose "run" arm is now conditional on a file-list probe. The unsafe shapes:
#   (a) the required `dependency-review` job gains a JOB-LEVEL `if:` — on a
#       merge_group ref the check could stop reporting and stall the queue;
#   (b) the manifest regex in dependency-review drifts narrower than the
#       action's real coverage — a manifest change skips review silently;
#   (c) a gated guard's own scanned surface escapes its detect pattern —
#       false-skip disables the gate;
#   (d) the fail-open branches are deleted — an API hiccup skips a gate.
#
# Pins are grep/structure-anchored, the same shape as pr-fanout-ledger.test.sh.
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail

passes=0
fails=0
FAILURES=()
pass() { passes=$((passes + 1)); }
fail() { fails=$((fails + 1)); FAILURES+=("$1"); printf 'FAIL: %s\n' "$1" >&2; }

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
# Since #8902 the dependency-review job lives folded inside pr-quality-guards.yml;
# the pins below apply to that file (job `dependency-review`, step `id: detect`).
DEP="$REPO_ROOT/.github/workflows/pr-quality-guards.yml"
PQG="$REPO_ROOT/.github/workflows/pr-quality-guards.yml"
CHECK_SH="$REPO_ROOT/.github/scripts"
for f in "$DEP" "$PQG"; do
  [ -f "$f" ] || { printf 'FAIL: %s not found\n' "$f" >&2; exit 2; }
done

echo "=== ci-path-gating: gating pins ==="

# A1 — dependency-review.yml carries the in-job detect step …
if grep -q 'id: detect' "$DEP"; then pass; else fail "A1: dependency-review detect step missing"; fi

# A2 — … the pull_request action step's if: reads steps.detect.outputs.deps …
if grep -q "steps.detect.outputs.deps" "$DEP"; then pass; else
  fail "A2: pull_request step not gated on steps.detect.outputs.deps"; fi

# A3 — … and the JOB carries no job-level `if:` (required check must always run).
job_if=$(python3 - "$DEP" <<'PY'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1]))
print(doc.get("jobs", {}).get("dependency-review", {}).get("if", ""))
PY
)
if [ -z "$job_if" ]; then pass; else fail "A3: dependency-review job-level if: present ($job_if)"; fi

# A4 — manifest regex covers the repo's real manifest set.
for m in 'package\.json' 'package-lock\.json' 'bun\.lock' 'requirements[^/]*\.txt' 'pyproject\.toml' 'go\.mod' 'Cargo\.toml' 'Gemfile'; do
  if grep -qF "$m" "$DEP"; then pass; else fail "A4: manifest regex missing $m"; fi
done

# A5 — ALL workflow files self-trigger: `uses:` in any .github/workflows/* is
# a github-actions dependency; gating only the single file would false-skip
# a vuln action added elsewhere.
if grep -q "github/workflows/" "$DEP" && ! grep -q "github/workflows/dependency-review\\.yml" "$DEP"; then pass; else
  fail "A5: dependency-review must trigger on ALL .github/workflows/ edits"; fi

# A6 — fail-open: exit-status capture (a `|| true` capture lets a failed page
# leave a truncated list → false-skip) plus the empty-list arm.
fetch_line=$(awk '/pulls\/\$PR_NUMBER\/files/ {print NR ":" $0; exit}' "$DEP")
if grep -q 'if ! files=$(gh api --paginate' "$DEP" && grep -q 'deps=true' "$DEP" \
   && ! printf '%s' "$fetch_line" | grep -c >/dev/null '|| true'; then
  pass
else
  fail "A6: dependency-review must gate on gh api EXIT STATUS, not emptiness"
fi
# A6b — extra manifest coverage added post-P1 (workflows ecosystem + stragglers).
for m in 'uv\.lock' 'deno\.jsonc' 'nuspec' 'vcxproj' 'lock\.json' 'Directory\.(Packages|Build)\.props' 'environment\.ya' 'requirements/[^/]+\.txt'; do
  if grep -qF "$m" "$DEP"; then pass; else fail "A6b: manifest regex missing $m"; fi
done

# B1 — pr-quality-guards detect job exists with the five outputs.
if grep -q '^  detect:' "$PQG"; then pass; else fail "B1: detect job missing"; fi
for o in settings_json worktrees webplat client_pii sweep; do
  if grep -q "$o:" "$PQG" && grep -q "outputs.$o" "$PQG"; then pass; else
    fail "B1: detect output $o missing"; fi
done

# B2 — the gated members live folded in `quality-advisory` (#12089): the
# umbrella carries `needs: detect` and each member STEP's `if:` names its
# detect output (the folded jobs' `needs: detect`-gated conditions were pushed
# down onto the member steps).
declare -A GATE=( [settings-json-integrity]=settings_json [stray-worktree-marker-block]=worktrees \
  [userid-bypass-lint]=webplat [client-pii-grep]=client_pii [sweep-completeness]=sweep )
ADV=$(awk -v j="  quality-advisory:" 'BEGIN{f=0} $0==j{f=1} f&&/^  [a-z]/&&$0!=j{exit} f' "$PQG")
if printf '%s' "$ADV" | grep -c >/dev/null 'needs: detect'; then pass; else
  fail "B2: quality-advisory missing needs: detect"; fi
# Per-member slice: the member's `- id:` line up to the next `- id:`. A
# block-wide grep would pass a member whose outputs.<flag> condition drifted
# onto a sibling step's `if:` — the binding must be step-local.
member_slice() {
  awk -v id="      - id: $1" '
    !done && $0 == id {f=1; print; next}
    f && /^[[:space:]]+- id:/ {f=0; done=1; next}
    f {print}' <<< "$ADV"
}
for job in "${!GATE[@]}"; do
  out="${GATE[$job]}"
  if member_slice "$job" | grep -c >/dev/null "outputs.$out"; then pass; else
    fail "B2: $job member step if: missing its own outputs.$out condition"; fi
done

# B3 — the required umbrella carries no `needs: detect` edge (required contexts
# must not depend on an advisory probe job). Anchored to the 4-space YAML key
# (job-attribute indent); the 2-space comments mention it as prose.
block=$(awk -v j="  quality-guards:" 'BEGIN{f=0} $0==j{f=1} f&&/^  [a-z]/&&$0!=j{exit} f' "$PQG")
if printf '%s' "$block" | grep -c >/dev/null '^    needs: detect'; then
  fail "B3: required job quality-guards reads needs: detect"; else pass; fi

# B4a — gated members run even when detect FAILS (needs.detect.result escape)
# — skip on proof, never on uncertainty. Bound per member step slice: each
# member's own `if:` must pair its flag with the result-escape disjunct.
for job in "${!GATE[@]}"; do
  out="${GATE[$job]}"
  if member_slice "$job" | grep -c >/dev/null "needs.detect.result != 'success'" \
     && member_slice "$job" | grep -c >/dev/null "outputs.$out"; then pass; else
    fail "B4a: $job member step if: lacks detect-failure escape + outputs.$out"; fi
done
if printf '%s' "$ADV" | grep -c >/dev/null 'always()' \
   && printf '%s' "$ADV" | grep -c >/dev/null "needs.detect.result != 'success'"; then pass; else
  fail "B4a: quality-advisory lacks the detect-failure escape (always() + result != success)"; fi
# B4b — same exit-status-capture rule for the detect job's file list.
if grep -q 'if ! files=$(gh api --paginate' "$PQG"; then pass; else
  fail "B4b: detect job must gate on gh api EXIT STATUS"; fi
# B4c — the sweep glob-char guard must include backslash (\| would swallow
# the next alternation → permanently dead trigger).
if grep -q 'grep -qE ..\[\*?[^]]*\\\\' "$PQG" || grep -qF '\\]' "$PQG"; then pass; else
  fail "B4c: sweep unresolvable-chars guard missing backslash"; fi

# B4 — fail-open: non-PR event / empty list emits all-true; registry unreadable → sweep=true.
if grep -q 'EVENT_NAME" != "pull_request"' "$PQG" && grep -q 'emit true' "$PQG" \
   && grep -q 'sweep=true' "$PQG"; then pass; else
  fail "B4: detect fail-open branches missing"; fi

# B5 — script-surface ⊆ detect-pattern (grep-anchored against the real scripts).
# check-settings-integrity.sh must concern itself only with .claude/settings.json.
if [ -f "$CHECK_SH/check-settings-integrity.sh" ] \
   && grep -qE '\.claude/settings\.json' "$CHECK_SH/check-settings-integrity.sh"; then pass; else
  fail "B5: check-settings-integrity.sh does not anchor .claude/settings.json"; fi
# check-client-pii-sentry.sh's find roots must be inside the client_pii regex roots.
if [ -f "$CHECK_SH/check-client-pii-sentry.sh" ]; then
  roots=$(grep -oE 'apps/web-platform/(lib|components|app|server)[^"'\'' ]*' "$CHECK_SH/check-client-pii-sentry.sh" | cut -d/ -f3 | sort -u)
  bad=""
  for r in $roots; do
    case "$r" in lib|components|app) ;; *) bad="$bad $r";; esac
  done
  if [ -z "$bad" ]; then pass; else fail "B5: client-pii finds outside detect roots:$bad"; fi
else
  fail "B5: check-client-pii-sentry.sh missing"
fi
# sweep-completeness' registry is the detect's source of truth.
if [ -f "$CHECK_SH/check-sweep-completeness.sh" ] \
   && grep -q 'enforcement-contracts.json' "$CHECK_SH/check-sweep-completeness.sh"; then pass; else
  fail "B5: check-sweep-completeness.sh does not read enforcement-contracts.json"; fi

echo "=== ci-path-gating: $passes passed, $fails failed ==="
[ "$fails" -eq 0 ] || { printf '%s\n' "${FAILURES[@]}" >&2; exit 1; }
