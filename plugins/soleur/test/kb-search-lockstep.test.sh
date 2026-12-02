#!/usr/bin/env bash
# kb-search-lockstep.test.sh — Guard 1 for Stage 2 kb-semantic (#13310, ADR-337).
# Asserts Stage 2 paraphrase retirement (stage-2-paraphrase-union-v1 / Phase 2.5 /
# kb-search-cache.sh removed), Stage 2 CLI/scope/script lockstep against paths.mjs,
# 22-word description cap, and 3 ensure-kb-index.sh ratchet lines.
set -uo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)"
SKILL="$REPO_ROOT/plugins/soleur/skills/kb-search/SKILL.md"
REF="$REPO_ROOT/plugins/soleur/skills/kb-search/references/phase-boundary-recall.md"
HYDRATE="$REPO_ROOT/plugins/soleur/skills/kb-search/scripts/hydrate-kb-semantic-deps.sh"
RECALL="$REPO_ROOT/plugins/soleur/skills/kb-search/scripts/kb-semantic-recall.sh"
CACHE_SCRIPT="$REPO_ROOT/plugins/soleur/skills/kb-search/scripts/kb-search-cache.sh"
PATHS_MJS="$REPO_ROOT/plugins/soleur/lib/kb-semantic/paths.mjs"

passes=0
fails=0
CASES_RUN=0
FAILED=()
pass() { passes=$((passes + 1)); echo "  PASS: $1"; }
fail() { fails=$((fails + 1)); FAILED+=("$1"); echo "  FAIL: $1" >&2; }

# INSTRUMENT SELF-TEST — verify both verdict helpers move their counters (AP-023).
_iv_p="$passes"; _iv_f="$fails"; _iv_n="${#FAILED[@]}"
{ pass "self-test"; fail "self-test"; } >/dev/null 2>&1
if [[ "$passes" -ne $((_iv_p + 1)) || "$fails" -ne $((_iv_f + 1)) || "${#FAILED[@]}" -ne $((_iv_n + 1)) ]]; then
  printf '[FATAL] kb-search-lockstep: instrument self-test failed\n' >&2
  exit 1
fi
passes=0; fails=0; FAILED=(); CASES_RUN=0

echo "=== kb-search Stage 2 lockstep & paraphrase retirement guard (#13310) ==="

check_retired_tokens() {
  local target_file="$1"
  ! grep -qE 'stage-2-paraphrase-union-v1|### Phase 2\.5|kb-search-cache\.sh' "$target_file"
}

# Case 1: SKILL.md exists and retired Stage 2 paraphrase tokens are absent.
CASES_RUN=$((CASES_RUN + 1))
if [[ -f "$SKILL" ]] && check_retired_tokens "$SKILL"; then
  pass "retired stage-2-paraphrase-union-v1, Phase 2.5, and kb-search-cache.sh from kb-search/SKILL.md"
else
  fail "retired Stage 2 paraphrase marker still present in kb-search/SKILL.md"
fi

# Case 2: kb-search-cache.sh deleted.
CASES_RUN=$((CASES_RUN + 1))
if [[ ! -e "$CACHE_SCRIPT" && ! -L "$CACHE_SCRIPT" ]]; then
  pass "deleted plugins/soleur/skills/kb-search/scripts/kb-search-cache.sh"
else
  fail "kb-search-cache.sh still exists"
fi

# Case 3: hydrate-kb-semantic-deps.sh exists and is executable.
CASES_RUN=$((CASES_RUN + 1))
if [[ -f "$HYDRATE" && -x "$HYDRATE" && ! -L "$HYDRATE" ]]; then
  pass "hydrate-kb-semantic-deps.sh exists and is executable"
else
  fail "hydrate-kb-semantic-deps.sh missing or not executable"
fi

# Case 4: kb-semantic-recall.sh exists and is executable.
CASES_RUN=$((CASES_RUN + 1))
if [[ -f "$RECALL" && -x "$RECALL" && ! -L "$RECALL" ]]; then
  pass "kb-semantic-recall.sh exists and is executable"
else
  fail "kb-semantic-recall.sh missing or not executable"
fi

# Case 5: phase-boundary-recall.md exists and has zero ${CLAUDE_PLUGIN_ROOT}/ tokens.
CASES_RUN=$((CASES_RUN + 1))
# shellcheck disable=SC2016
if [[ -f "$REF" ]] && ! grep -Fq '${CLAUDE_PLUGIN_ROOT}/' "$REF" && grep -Fq '<plugin-root>' "$REF"; then
  pass "phase-boundary-recall.md exists with <plugin-root> and zero loader-token links"
else
  fail "phase-boundary-recall.md missing or contains forbidden loader-token link"
fi

# Case 6: SKILL.md documents --semantic, --scope, --limit, links phase-boundary-recall.md, zero backticked relative refs.
CASES_RUN=$((CASES_RUN + 1))
# shellcheck disable=SC2016
if grep -Fq -- '--semantic' "$SKILL" \
  && grep -Fq -- '--scope' "$SKILL" \
  && grep -Fq -- '--limit' "$SKILL" \
  && grep -Fq '[phase-boundary-recall.md](./references/phase-boundary-recall.md)' "$SKILL" \
  && ! grep -qE '`(references|scripts)/' "$SKILL"; then
  pass "kb-search/SKILL.md documents --semantic/--scope/--limit and links phase-boundary-recall.md"
else
  fail "kb-search/SKILL.md missing Stage 2 CLI docs or link"
fi

# Case 7: Dynamic SCOPE_PREFIXES exact-set parity between paths.mjs, kb-search/SKILL.md, and kb-semantic-recall.sh.
CASES_RUN=$((CASES_RUN + 1))
if python3 - "$PATHS_MJS" "$SKILL" "$RECALL" <<'PYEOF'
import re, sys

paths_src = open(sys.argv[1], encoding="utf-8").read()
skill_src = open(sys.argv[2], encoding="utf-8").read()
recall_src = open(sys.argv[3], encoding="utf-8").read()

m = re.search(r"export\s+const\s+SCOPE_PREFIXES\s*=\s*Object\.freeze\(\{([\s\S]*?)\}\);", paths_src)
if not m:
    print("SCOPE_PREFIXES not found in paths.mjs", file=sys.stderr)
    sys.exit(1)

pairs = re.findall(r'^\s*([a-zA-Z0-9_]+)\s*:\s*"([^"]+)"', m.group(1), re.M)
if len(pairs) < 4:
    print(f"unexpected SCOPE_PREFIXES count: {pairs}", file=sys.stderr)
    sys.exit(1)
expected_scopes = {k for k, _ in pairs}

# Strip comment lines from recall_src and extract the executable `case "$SCOPE" in ...)` arms.
recall_code = "\n".join(ln for ln in recall_src.splitlines() if not ln.lstrip().startswith("#"))
cm = re.search(r'case\s+"\$SCOPE"\s+in\s*\n\s*([a-zA-Z0-9_|]+)\)', recall_code)
if not cm:
    print('case "$SCOPE" arm not found in kb-semantic-recall.sh', file=sys.stderr)
    sys.exit(1)
recall_scopes = set(cm.group(1).split("|"))
if recall_scopes != expected_scopes:
    print(f"recall scope set mismatch: {sorted(recall_scopes)} != {sorted(expected_scopes)}", file=sys.stderr)
    sys.exit(1)

# Parse the documented `--scope <enum>` in SKILL.md usage line and check exact set equality.
sm = re.search(r'--scope\s+([a-zA-Z0-9_]+(?:\|[a-zA-Z0-9_]+)+)', skill_src)
if not sm:
    print("--scope enum not found in kb-search/SKILL.md", file=sys.stderr)
    sys.exit(1)
skill_scopes = set(sm.group(1).split("|"))
if skill_scopes != expected_scopes:
    print(f"SKILL.md scope set mismatch: {sorted(skill_scopes)} != {sorted(expected_scopes)}", file=sys.stderr)
    sys.exit(1)

# Verify each SCOPE_PREFIXES path appears in SKILL.md Support-persona mapping.
for scope_name, prefix in pairs:
    if f"`{scope_name}`" not in skill_src or f"`{prefix}`" not in skill_src:
        print(f"SKILL.md missing Support-persona scope mapping for {scope_name} -> {prefix}", file=sys.stderr)
        sys.exit(1)
PYEOF
then
  pass "dynamic SCOPE_PREFIXES exact set in paths.mjs matches kb-search/SKILL.md and kb-semantic-recall.sh"
else
  fail "SCOPE_PREFIXES drift between paths.mjs, SKILL.md, and kb-semantic-recall.sh"
fi

# Case 8: kb-search/SKILL.md frontmatter description stays <= 22 words.
CASES_RUN=$((CASES_RUN + 1))
desc_words="$(python3 - "$SKILL" <<'PYEOF'
import re, sys
src = open(sys.argv[1], encoding="utf-8").read()
fm = re.match(r"^---\n([\s\S]*?)\n---", src)
if not fm:
    sys.exit(1)
m = re.search(r'^description:\s*"([^"]+)"', fm.group(1), re.M)
if not m:
    sys.exit(1)
print(len(m.group(1).split()))
PYEOF
)" || desc_words="999"
if [[ "$desc_words" -le 22 ]]; then
  pass "kb-search/SKILL.md description word count=${desc_words} (<= 22 cap)"
else
  fail "kb-search/SKILL.md description grew to ${desc_words} words (> 22 cap)"
fi

# Case 9: kb-search/SKILL.md preserves all 3 bash scripts/ensure-kb-index.sh ratchet sites.
CASES_RUN=$((CASES_RUN + 1))
ensure_count="$(grep -c 'bash scripts/ensure-kb-index.sh' "$SKILL" || true)"
if [[ "$ensure_count" -eq 3 ]]; then
  pass "kb-search/SKILL.md preserves exact 3 bash scripts/ensure-kb-index.sh ratchet lines"
else
  fail "kb-search/SKILL.md ensure-kb-index.sh count=${ensure_count} (expected 3)"
fi

# Case 10: Positive control — retirement predicate flags synthetic stage-2-paraphrase-union-v1 input.
CASES_RUN=$((CASES_RUN + 1))
if ! check_retired_tokens <(printf '<!-- stage-2-paraphrase-union-v1 -->\n'); then
  pass "positive control: retirement scanner flags synthetic stage-2-paraphrase-union-v1"
else
  fail "positive control: retirement scanner failed to flag synthetic retired token"
fi

# Conservation + anti-vacuity floor (AP-023).
if [[ $((passes + fails)) -ne "$CASES_RUN" ]]; then
  printf '[FATAL] kb-search-lockstep: conservation failed (passes=%s fails=%s cases=%s)\n' "$passes" "$fails" "$CASES_RUN" >&2
  exit 1
fi
MIN_CASES=10
if [[ "$CASES_RUN" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] kb-search-lockstep: CASES_RUN=%s < MIN_CASES=%s\n' "$CASES_RUN" "$MIN_CASES" >&2
  exit 1
fi

echo "kb-search-lockstep.test.sh: cases_run=${CASES_RUN} passes=${passes} fails=${fails}"
if [[ "$fails" -gt 0 ]]; then
  exit 1
fi
echo "kb-search-lockstep: ok"
