#!/usr/bin/env bash
# learning-retrieval-bench.sh — one-shot retrieval diagnostic for knowledge-base/project/learnings/
#
# Plan:       knowledge-base/project/plans/archive/20261013-014038-2026-05-19-feat-learnings-retrieval-bench-plan.md
# Spec:       knowledge-base/project/specs/archive/20261013-014038-feat-learnings-retrieval-bench/spec.md
# Brainstorm: knowledge-base/project/brainstorms/archive/20261013-014038-2026-05-19-learnings-retrieval-bench-brainstorm.md
# Precedent:  scripts/compound-promote.sh:124-200 (Anthropic curl + jq pattern, ADR-021)
#
# Schema versions for knowledge-base/project/learning-retrieval-metrics-<date>.json:
#   schema: 1 — initial (#4043).
#   schema: 2 — Stage 2 (#4176): adds top-level r5_identity / r5_light /
#               r5_heavy for the kbsearch retriever (split from the
#               combined r5 object) so ladder triage can read R@5 per
#               bucket without re-aggregating.
#   schema: 3 — Stage 3 gate (#4206 / #12525): adds sampled_query_count,
#               sample_seed, hybrid retriever metrics (r5/r10/mrr *_hybrid),
#               gap_hybrid_vs_grep, hybrid_config, and stage3_gate with
#               Wilson 95% CI lower bound while preserving all schema: 2 keys.
#
# Closes #4043 once committed alongside output learning + sibling JSON.
#
# Usage:
#   bash scripts/learning-retrieval-bench.sh                # informational; prints cost estimate + exits 0
#   bash scripts/learning-retrieval-bench.sh --confirm      # full run (~50 min, ~$2.68)
#   bash scripts/learning-retrieval-bench.sh --confirm --hybrid --sample 1500 --metrics-only
#   bash scripts/learning-retrieval-bench.sh --self-test    # inline synthesized-fixture tests
#
# Test-only:
#   --corpus-count-override <N>   short-circuit corpus walk to value N
#
# Self-test env-var hooks (per cq-test-fixtures-synthesized-only):
#   LEARNINGS_ROOT, INDEX_PATH, OUTPUT_DIR  redirect script reads/writes
#   CURL_BIN, HYBRID_CLI, NODE_BIN          inject mocks for API / hybrid tests

set -euo pipefail

# (#7797) Refuse to run under shell tracing while a live credential is set: `set -x`
# would trace the token into whatever collects this script's output. `case "$-" in *x*)`
# tests whether tracing is ON rather than enumerating the eight ways to turn it on, two
# of which carry no `-x` token at all.
case "$-" in
  *x*)
    if [ -n "${ANTHROPIC_API_KEY:+x}${WILL_NEED_API_KEY:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

# Canonical fixture-dir guard (BYTE-IDENTICAL to plugins/soleur/test/test-helpers.sh; fixture-dir-operand-assert.test.sh compares every copy).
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

# Hermeticity for --self-test: an inherited GIT_DIR / GIT_WORK_TREE / GIT_INDEX_FILE (a git hook exports
# them) redirects the git calls below AND every fixture repository the self-test builds, so the run fails
# or, worse, writes into the caller's repository. Scrub the whole GIT_ prefix, not a hand-listed set. Only
# for --self-test: a real run legitimately honours the caller's git environment.
for _a in "$@"; do
  if [[ "$_a" == "--self-test" ]]; then
    for _v in $(compgen -e | grep '^GIT_' || true); do unset "$_v"; done
    break
  fi
done
unset _a _v

# ─── globals ────────────────────────────────────────────────────────────────
REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
LEARNINGS_ROOT="${LEARNINGS_ROOT:-$REPO_ROOT/knowledge-base/project/learnings}"
INDEX_PATH="${INDEX_PATH:-$REPO_ROOT/knowledge-base/INDEX.md}"
# INDEX.md is an untracked cache (ADR-235), so refresh it before reading. ONLY when
# INDEX_PATH is the default: an explicitly-set INDEX_PATH names a corpus the caller owns —
# typically a frozen snapshot so two bench runs are comparable — and regenerating over it
# would silently change the thing being measured.
# (Compared by VALUE, not by whether INDEX_PATH is set: the assignment above always sets it,
# so a `${INDEX_PATH+x}` test here would be dead.)
if [[ "$INDEX_PATH" == "$REPO_ROOT/knowledge-base/INDEX.md" ]]; then
  [[ -f "$REPO_ROOT/scripts/ensure-kb-index.sh" ]] \
    && bash "$REPO_ROOT/scripts/ensure-kb-index.sh" --soft || true
fi
OUTPUT_DIR="${OUTPUT_DIR:-$REPO_ROOT/knowledge-base/project}"
CURL_BIN="${CURL_BIN:-curl}"
SCRIPT_DIR_BENCH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HYBRID_CLI="${HYBRID_CLI:-$SCRIPT_DIR_BENCH/../plugins/soleur/lib/kb-semantic-cli.mjs}"
NODE_BIN="${NODE_BIN:-node}"

CONFIRM=0
SELF_TEST=0
CORPUS_COUNT_OVERRIDE=""
CACHE_PARAPHRASES=""
NO_PARAPHRASE="${NO_PARAPHRASE:-0}"
HYBRID=0
SAMPLE_SIZE=""
SAMPLE_SEED="stage1-2026-12-01"
METRICS_ONLY=0
HYBRID_MODEL=""
HYBRID_MODEL_DIR=""
HYBRID_RRF_K=""
HYBRID_W_LEX=""
HYBRID_W_VEC=""
MODEL_ID="claude-haiku-5-5"
ANTHROPIC_VERSION="2023-06-01"
ANTHROPIC_ENDPOINT="https://api.anthropic.com/v1/messages"
COST_CEILING_USD=5.00
# Per-file cost estimates were calibrated against Haiku 4.5. Haiku 5.5 is about 10x cheaper per
# token (about 7.7x after its tokenizer's ~30% inflation), so these OVER-estimate; the ceiling
# below can therefore refuse a run that would fit. Conservative on purpose: re-calibrate from a
# real --confirm run before relying on a tighter estimate.
LIGHT_COST_PER_FILE=0.0010
HEAVY_COST_PER_FILE=0.0015
HEADROOM_FACTOR="1.10"
MAX_TOKENS=512

# ─── arg parsing ────────────────────────────────────────────────────────────
print_help() {
  cat <<'HELP'
learning-retrieval-bench.sh — one-shot retrieval diagnostic for knowledge-base/project/learnings/

Plan:       knowledge-base/project/plans/archive/20261013-014038-2026-05-19-feat-learnings-retrieval-bench-plan.md
Spec:       knowledge-base/project/specs/archive/20261013-014038-feat-learnings-retrieval-bench/spec.md
Brainstorm: knowledge-base/project/brainstorms/archive/20261013-014038-2026-05-19-learnings-retrieval-bench-brainstorm.md
Precedent:  scripts/compound-promote.sh:124-200 (Anthropic curl + jq pattern, ADR-021)

Usage:
  bash scripts/learning-retrieval-bench.sh                       # informational; prints cost estimate + exits 0
  bash scripts/learning-retrieval-bench.sh --confirm             # full run (~50 min, ~$3.07)
  bash scripts/learning-retrieval-bench.sh --self-test           # inline synthesized-fixture tests

Flags:
  --confirm                       Required to actually execute the full bench (cost-gated).
  --self-test                     Run the inline self-test suite; no Anthropic calls.
  --corpus-count-override <N>     Test-only: short-circuit corpus walk to value N.
  --cache-paraphrases <path>      Write/read paraphrases NDJSON at <path>. Survives EXIT-trap rm.
                                  Cache-hit rerun (full corpus coverage in <path>) skips Phase 2
                                  entirely — no Anthropic key required and no spend.
  --no-paraphrase                 Skip Stage 2 query-paraphrase union (#4176). Equivalent to
                                  exporting NO_PARAPHRASE=1. Forces every kbsearch_rank invocation
                                  to use only the baseline two-tier grep.
  --hybrid                        Enable Stage 3 local hybrid retriever arm (#4206 / #12525).
                                  Forces NO_PARAPHRASE=1 and evaluates stage3_gate (exit 1 on fail).
  --sample <K>                    Deterministic sha256(seed+"\n"+path) query subsample (unions
                                  present FIXTURE_SEEDS) while searching the FULL corpus.
  --sample-seed <str>             Seed for --sample (default: stage1-2026-12-01).
  --metrics-only                  Emit sibling schema: 3 JSON without writing a diagnostic learning.
  --model <id>                    Hybrid embedding model id (forwarded to kb-semantic-cli.mjs).
  --model-dir <dir>               Local model weights dir (forwarded to kb-semantic-cli.mjs).
  --rrf-k <num>                   RRF k constant (forwarded to kb-semantic-cli.mjs).
  --w-lex <num>                   Lexical RRF weight (forwarded to kb-semantic-cli.mjs).
  --w-vec <num>                   Vector RRF weight (forwarded to kb-semantic-cli.mjs).
  --help, -h                      This text.

Closes #4043 once committed alongside output learning + sibling JSON.

Env-var hooks (self-test fixture overrides only — cq-test-fixtures-synthesized-only):
  LEARNINGS_ROOT, INDEX_PATH, OUTPUT_DIR     redirect script reads/writes
  CURL_BIN, HYBRID_CLI, NODE_BIN             inject mocks for API / hybrid tests
HELP
}

while (( $# > 0 )); do
  case "$1" in
    --confirm)                    CONFIRM=1 ;;
    --self-test)                  SELF_TEST=1 ;;
    --corpus-count-override)      CORPUS_COUNT_OVERRIDE="${2:?--corpus-count-override requires a value}"; shift ;;
    --cache-paraphrases)          CACHE_PARAPHRASES="${2:?--cache-paraphrases requires a path}"; shift ;;
    --no-paraphrase)              NO_PARAPHRASE=1 ;;
    --hybrid)                     HYBRID=1 ;;
    --sample)                     SAMPLE_SIZE="${2:?--sample requires a positive integer}"; shift ;;
    --sample-seed)                SAMPLE_SEED="${2:?--sample-seed requires a value}"; shift ;;
    --metrics-only)               METRICS_ONLY=1 ;;
    --model)                      HYBRID_MODEL="${2:?--model requires a value}"; shift ;;
    --model-dir)                  HYBRID_MODEL_DIR="${2:?--model-dir requires a value}"; shift ;;
    --rrf-k)                      HYBRID_RRF_K="${2:?--rrf-k requires a value}"; shift ;;
    --w-lex)                      HYBRID_W_LEX="${2:?--w-lex requires a value}"; shift ;;
    --w-vec)                      HYBRID_W_VEC="${2:?--w-vec requires a value}"; shift ;;
    --help|-h)                    print_help; exit 0 ;;
    *)
      echo "error: unknown arg: $1" >&2
      echo "run with --help for usage." >&2
      exit 1
      ;;
  esac
  shift
done

if [[ -n "$SAMPLE_SIZE" ]] && ! [[ "$SAMPLE_SIZE" =~ ^[1-9][0-9]*$ ]]; then
  echo "error: --sample must be a positive integer (got: $SAMPLE_SIZE)" >&2
  exit 1
fi

# ─── Phase 0: preconditions ─────────────────────────────────────────────────
require_deps() {
  local missing=()
  for c in jq curl git awk sed grep tr find mktemp; do
    if ! command -v "$c" >/dev/null 2>&1; then
      missing+=("$c")
    fi
  done
  if (( ${#missing[@]} > 0 )); then
    echo "error: missing required commands: ${missing[*]}" >&2
    exit 1
  fi
  if (( HYBRID == 1 )); then
    if ! command -v "$NODE_BIN" >/dev/null 2>&1; then
      echo "error: --hybrid requires $NODE_BIN on PATH" >&2
      exit 1
    fi
    if [[ ! -f "$HYBRID_CLI" ]]; then
      echo "error: --hybrid CLI not found at $HYBRID_CLI" >&2
      exit 1
    fi
    if ! "$NODE_BIN" --no-warnings=ExperimentalWarning --input-type=module -e '
      import { DatabaseSync } from "node:sqlite";
      const db = new DatabaseSync(":memory:");
      db.exec("CREATE VIRTUAL TABLE t USING fts5(body);");
    ' >/dev/null 2>&1; then
      echo "error: --hybrid requires Node 22.13+ with built-in node:sqlite FTS5" >&2
      exit 1
    fi
  fi
}

require_worktree() {
  if [[ "$(git rev-parse --is-bare-repository 2>/dev/null || echo true)" == "true" ]]; then
    echo "error: must run inside a worktree (not a bare repo). cd into .worktrees/<branch>/ first." >&2
    exit 1
  fi
}

require_api_key() {
  if [[ -z "${ANTHROPIC_API_KEY:-}" ]]; then
    echo "error: ANTHROPIC_API_KEY not set. Export it before running." >&2
    exit 1
  fi
}

# The API key reaches curl on a stdin config (`header = "x-api-key: <key>"`), a quoted
# line-oriented grammar: a quote or newline inside the key would end the header value and
# let the rest be read as further directives (a second `url =`, a `proxy =`). So the key
# must match the token class `[A-Za-z0-9._~+/=-]` or the bench refuses, value-free. The
# refusal MUST be raised in the main shell before the first anthropic_paraphrase call and
# must NEVER be folded into "(API_ERROR)": that string means "the API failed twice" and
# the bench would otherwise finish a ~50 minute run reporting every paraphrase as an API
# error for what is a local credential typo.
# anthropic_key_reason prints the reason (token_shape|control_char) for a key outside the
# class and nothing for a conforming, unset or empty key (unset/empty keep their own
# refusals: require_api_key, and the `-n` gate in kbsearch_rank). `LC_ALL=C` pins both the
# range and `[[:cntrl:]]`.
anthropic_key_reason() {
  local LC_ALL=C
  case "${ANTHROPIC_API_KEY:-}" in
    '') ;;
    *[[:cntrl:]]*) printf control_char ;;
    *[!A-Za-z0-9._~+/=-]*) printf token_shape ;;
  esac
}

refuse_malformed_api_key() {
  local reason
  reason=$(anthropic_key_reason)
  [[ -z "$reason" ]] && return 0
  printf 'SOLEUR_CREDENTIAL_REFUSED script=learning-retrieval-bench reason=%s\n' "$reason" >&2
  echo "error: ANTHROPIC_API_KEY has characters outside [A-Za-z0-9._~+/=-]; refusing before any API call." >&2
  exit 1
}

count_corpus() {
  if [[ -n "$CORPUS_COUNT_OVERRIDE" ]]; then
    echo "$CORPUS_COUNT_OVERRIDE"
    return
  fi
  find "$LEARNINGS_ROOT" -type f -name "*.md" -not -path "*/archive/*" 2>/dev/null | wc -l | tr -d ' '
}

# Cost = (light_per_file + heavy_per_file) × N × headroom; printed in USD.
estimate_cost_usd() {
  local n="$1"
  awk -v n="$n" -v l="$LIGHT_COST_PER_FILE" -v h="$HEAVY_COST_PER_FILE" -v hr="$HEADROOM_FACTOR" \
    'BEGIN { printf "%.4f", (n * (l + h)) * hr }'
}

phase0_cost_gate() {
  local n="$1" cost="$2" ceiling="$COST_CEILING_USD"
  echo "Corpus size: $n files"
  echo "Light pass:  \$$(awk -v n="$n" -v r="$LIGHT_COST_PER_FILE" 'BEGIN { printf "%.4f", n*r }') (Haiku, ~$LIGHT_COST_PER_FILE/file)"
  echo "Heavy pass:  \$$(awk -v n="$n" -v r="$HEAVY_COST_PER_FILE" 'BEGIN { printf "%.4f", n*r }') (Haiku, ~$HEAVY_COST_PER_FILE/file)"
  echo "Estimated:   \$${cost} (incl. 10% headroom)"
  echo "Ceiling:     \$${ceiling}"
  if awk -v c="$cost" -v cap="$ceiling" 'BEGIN { exit !(c+0 > cap+0) }'; then
    echo "error: estimated cost \$${cost} exceeds \$${ceiling} ceiling. Refusing to proceed." >&2
    exit 1
  fi
}

# ─── Phase 1: corpus indexing + ground-truth extraction ─────────────────────
# Frontmatter parser uses the canonical `/^---$/{c++; next} c==1` block so
# mid-body `---` horizontal rules don't false-match as frontmatter close.
extract_frontmatter_description() {
  local f="$1"
  awk '
    BEGIN { c=0 }
    /^---$/ { c++; next }
    c==1 && /^description:/ {
      sub(/^description:[[:space:]]*/, "")
      sub(/^"/, ""); sub(/"$/, "")
      print
      exit
    }
    c>=2 { exit }
  ' "$f"
}

# Has YAML frontmatter? = file begins with `---` and contains a closing `---`
# before any content past line 1.
has_frontmatter() {
  local f="$1"
  awk '
    BEGIN { c=0 }
    /^---$/ { c++; if (c==2) { print "yes"; exit } next }
    c==0 && NF { exit }
  ' "$f"
}

extract_problem_section() {
  local f="$1"
  # awk extracts everything between `## Problem` and the next `## ` heading
  # (exclusive on both bounds). Truncated in-awk (no `| head -c`) to avoid SIGPIPE under pipefail.
  awk '
    /^## Problem$/ { in_section = 1; next }
    in_section && /^## / { exit }
    in_section && NF { out = out (length(out) ? "\n" : "") $0 }
    END { if (length(out)) printf "%s", substr(out, 1, 2000) }
  ' "$f"
}

has_problem_section() {
  local f="$1"
  if grep -q "^## Problem$" "$f" 2>/dev/null; then
    echo "yes"
  fi
}

extract_title_paragraph() {
  local f="$1"
  awk '
    /^# / { found=1; next }
    found && /^$/ { if (started) exit; next }
    found && !/^$/ { started=1; out = out (length(out) ? "\n" : "") $0; next }
    END { if (length(out)) printf "%s", substr(out, 1, 2000) }
  ' "$f"
}

extract_first_500() {
  local f="$1"
  # Skip frontmatter if present (lines between the two `---`s); truncated in-awk (no `| head -c`).
  awk '
    BEGIN { c=0 }
    /^---$/ { c++; next }
    c<2 && /^---$/ { next }
    c>=2 || c==0 { gsub(/\r/, ""); out = out (length(out) ? "\n" : "") $0 }
    END { if (length(out)) printf "%s", substr(out, 1, 500) }
  ' "$f"
}

# Returns: ground_truth string (truncated 2000 chars).
extract_ground_truth() {
  local f="$1" gt=""
  gt="$(extract_frontmatter_description "$f" 2>/dev/null || true)"
  if [[ -n "$gt" ]]; then printf '%s' "${gt:0:2000}"; return; fi
  gt="$(extract_problem_section "$f" 2>/dev/null || true)"
  if [[ -n "$gt" ]]; then printf '%s' "${gt:0:2000}"; return; fi
  gt="$(extract_title_paragraph "$f" 2>/dev/null || true)"
  if [[ -n "$gt" ]]; then printf '%s' "${gt:0:2000}"; return; fi
  extract_first_500 "$f"
}

# Classify which step of the fallback chain produced the ground-truth.
classify_extraction() {
  local f="$1"
  if [[ -n "$(extract_frontmatter_description "$f" 2>/dev/null || true)" ]]; then
    echo "description"; return
  fi
  if [[ -n "$(extract_problem_section "$f" 2>/dev/null || true)" ]]; then
    echo "problem_section"; return
  fi
  if [[ -n "$(extract_title_paragraph "$f" 2>/dev/null || true)" ]]; then
    echo "title_paragraph"; return
  fi
  echo "first_500"
}

# synced_to: parser — emits JSON array (possibly empty).
# Scalar shape:  synced_to: foo            → ["foo"]
# Scalar shape:  synced_to: "foo/bar"      → ["foo/bar"]
# Inline-array:  synced_to: [a, b]         → ["a","b"]   (bracketed flow)
# List shape:    synced_to:\n  - foo       → ["foo"]
#                  - bar                   → ["foo","bar"]
extract_synced_to() {
  local f="$1"
  awk '
    BEGIN { c=0; out=""; in_list=0 }
    /^---$/ { c++; next }
    c!=1 { next }
    in_list==1 {
      if (match($0, /^[[:space:]]+-[[:space:]]*/)) {
        v = substr($0, RLENGTH+1)
        gsub(/^"|"$/, "", v); gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
        if (length(v)) out = out (length(out) ? "," : "") "\"" v "\""
        next
      } else {
        in_list = 0
        # fall through to top-level matching
      }
    }
    /^synced_to:/ {
      val = $0; sub(/^synced_to:[[:space:]]*/, "", val)
      if (length(val) == 0) { in_list = 1; next }
      # Inline-bracket flow array: synced_to: [a, b, "c"]
      if (match(val, /^\[.*\]$/)) {
        inner = substr(val, 2, length(val) - 2)
        n = split(inner, arr, /,/)
        for (i = 1; i <= n; i++) {
          v = arr[i]
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
          gsub(/^"|"$/, "", v)
          if (length(v)) out = out (length(out) ? "," : "") "\"" v "\""
        }
        next
      }
      # Scalar
      gsub(/^"|"$/, "", val); gsub(/^[[:space:]]+|[[:space:]]+$/, "", val)
      if (length(val)) out = "\"" val "\""
      next
    }
    END { printf "[%s]", out }
  ' "$f"
}

# Walk corpus → /tmp/corpus.ndjson with {path, ground_truth, has_frontmatter, has_problem_section, synced_to}.
# Optional 2nd arg: file of relative paths to index (used by --sample so Phase 1 stays fast
# while Phase 3 still searches the FULL corpus).
build_corpus_index() {
  local out="$1" selected_list="${2:-}" file rel gt fm ps st gt_b64
  : > "$out"
  local input_list
  input_list=$(mktemp)
  if [[ -n "$selected_list" && -s "$selected_list" ]]; then
    while IFS= read -r rel; do
      [[ -n "$rel" ]] && printf '%s/%s\n' "$REPO_ROOT" "$rel"
    done < "$selected_list" > "$input_list"
  else
    find "$LEARNINGS_ROOT" -type f -name "*.md" -not -path "*/archive/*" -not -name "INDEX.md" | LC_ALL=C sort > "$input_list"
  fi
  while IFS= read -r file; do
    [[ -f "$file" ]] || continue
    rel="${file#"$REPO_ROOT/"}"
    gt="$(extract_ground_truth "$file")"
    fm="$(has_frontmatter "$file")"
    ps="$(has_problem_section "$file")"
    st="$(extract_synced_to "$file")"
    # Encode ground_truth defensively — embedded quotes and newlines must not
    # break the NDJSON line. jq -Rs reads stdin as a single string and JSON-
    # escapes it; the result is a quoted JSON string we pass as --argjson.
    gt_b64=$(printf '%s' "$gt" | jq -Rs .)
    jq -nc \
      --arg path "$rel" \
      --argjson ground_truth "$gt_b64" \
      --arg has_frontmatter "${fm:-no}" \
      --arg has_problem_section "${ps:-no}" \
      --argjson synced_to "$st" \
      '{path: $path, ground_truth: $ground_truth, has_frontmatter: $has_frontmatter, has_problem_section: $has_problem_section, synced_to: $synced_to}' \
      >> "$out"
  done < "$input_list"
  rm -f "$input_list"
}

# ─── Phase 2: paraphrase generation (light + heavy) ─────────────────────────
PROMPT_LIGHT='You are a paraphrase generator. Given a learning-summary passage from a software engineering knowledge base, produce a SHORT (1-2 sentence) paraphrase that preserves the technical terms verbatim but substitutes synonyms for surrounding verbs and connectors. Output ONLY the paraphrase as a single line of plain text — no preamble, no quotes, no markdown.'
PROMPT_HEAVY='You are a paraphrase generator. Given a learning-summary passage from a software engineering knowledge base, produce a SHORT (1-2 sentence) reformulation in a DIFFERENT framing: change sentence shape, swap nouns for verbs where natural, and avoid reusing the same technical terms unless the term IS the canonical name (e.g., "Postgres", "RLS", a file path). Output ONLY the reformulation as a single line of plain text — no preamble, no quotes, no markdown.'
# stage-2-paraphrase-union-v1 (#4176): historical query-side paraphrase pre-pass
# benchmark retained for reproducibility after Stage 2 hybrid semantic retirement
# (ADR-337, #13310). Retired from plugins/soleur/skills/kb-search/SKILL.md.
PROMPT_QUERY_PARAPHRASE='You are a query paraphrase generator. Given a search query against a software engineering knowledge base, produce a SHORT (1 sentence or less) reformulation in a DIFFERENT vocabulary: swap verbs for nouns where natural, substitute domain-canonical synonyms (e.g., "saturating workers" → "connection pool exhaustion"), and keep the query terse. Output ONLY the reformulation as a single line of plain text — no preamble, no quotes, no markdown.'

# Returns: paraphrase text (newlines stripped). On API failure twice in a row,
# returns the literal string "(API_ERROR)" so downstream lookup yields 0 hits.
anthropic_paraphrase() {
  local prompt="$1" ground_truth="$2" req resp text stop_reason rc body
  req=$(jq -nc \
    --arg model "$MODEL_ID" \
    --argjson max_tokens "$MAX_TOKENS" \
    --arg prompt "$prompt" \
    --arg gt "$ground_truth" \
    '{model: $model, max_tokens: $max_tokens, messages: [{role:"user", content: ($prompt + "\n\nPassage:\n" + $gt)}]}')
  # Last-resort defence only: the main shell already refused a malformed key before the first
  # call (refuse_malformed_api_key). This function usually runs inside `$(...)`, where an `exit`
  # only leaves the subshell, so it returns a distinct non-zero status with the marker rather
  # than ever printing "(API_ERROR)" for a credential problem.
  local _kreason
  _kreason=$(anthropic_key_reason)
  if [[ -n "$_kreason" ]]; then
    printf 'SOLEUR_CREDENTIAL_REFUSED script=learning-retrieval-bench reason=%s\n' "$_kreason" >&2
    return 3
  fi
  local _try
  for _try in 1 2; do
    # The key rides a stdin config fed by a PROCESS SUBSTITUTION (never `printf | curl`: under
    # pipefail a consumer that never reads stdin can make the producer die on SIGPIPE -> 141), not
    # an argument: an argv header is readable by every local user in /proc/<pid>/cmdline and
    # `ps` (argv-bearer sweep S2, D7). `--disable` is FIRST (it aborts ~/.curlrc parsing) and
    # `--noproxy '*'` keeps an ALL_PROXY/HTTPS_PROXY from redirecting the credentialed request.
    # The body stays `-d "$req"` (non-secret corpus text).
    resp=$("$CURL_BIN" --disable --noproxy '*' -sS -w '\n__HTTP_STATUS__:%{http_code}' "$ANTHROPIC_ENDPOINT" \
      -H "anthropic-version: $ANTHROPIC_VERSION" \
      -H "content-type: application/json" \
      -d "$req" \
      --config - < <(printf 'header = "x-api-key: %s"\n' "$ANTHROPIC_API_KEY") 2>/dev/null || true)
    rc=$(printf '%s' "$resp" | awk -F: '/^__HTTP_STATUS__:/{print $2}' | tr -d ' ')
    body=$(printf '%s' "$resp" | sed '/^__HTTP_STATUS__:/d')
    if [[ "$rc" =~ ^2[0-9][0-9]$ ]]; then
      text=$(printf '%s' "$body" | jq -r '[.content[]? | select(.type == "text") | .text | strings] | last // empty' 2>/dev/null || echo "")
      stop_reason=$(printf '%s' "$body" | jq -r '.stop_reason // empty' 2>/dev/null || echo "")
      if [[ -n "$text" && "$stop_reason" != "end_turn" ]]; then
        echo "warn: unfinished paraphrase (stop_reason=${stop_reason//[^a-z_]/}), not used" >&2
      elif [[ -n "$text" ]]; then
        # MANDATORY newline strip (Sharp Edges: multi-line paraphrase breaks grep -F).
        printf '%s' "$text" | tr -d '\n\r' | tr -s ' '
        return 0
      fi
    fi
    sleep 5
  done
  echo "(API_ERROR)"
  return 0
}

# ─── Phase 3: dual-retriever lookup ─────────────────────────────────────────
#
# **Methodology (revised post-first-run).** The original plan §Phase 3
# passed the full paraphrase sentence as the `grep -F` query. Real
# kb-search consumes a short $KEYWORD; an agent doesn't paste a paragraph.
# A sentence-paraphrase never substring-matches verbatim source text →
# the previous run produced R@5(light|heavy) ≡ 0 across the corpus
# (methodology floor, not a retrieval finding).
#
# This revision extracts keywords from each (identity|light|heavy) query
# via a bash heuristic — lowercase, tokenize on non-alphanumerics, drop
# stopwords + tokens < 4 chars, dedup, take top-K longest. Retrieval is
# now token-overlap ranking: score each candidate path by the number of
# distinct extracted tokens that substring-match the file/INDEX line.
# Applied uniformly to identity/light/heavy so the honesty gap signal
# stays apples-to-apples.
#
# Three layers of `grep -F` safety preserved (per-token now, not per-query):
#   1. double-quote "$token"  → shell never expands $(...) / backticks / globs
#   2. -F                     → grep treats token as fixed string (no regex)
#   3. --                     → grep refuses to interpret leading `-` as a flag

# Common English stopwords + bench-noise terms. Comma-separated for awk.
STOPWORDS="about,above,after,again,against,also,although,always,among,because,before,being,below,between,both,call,calls,came,case,cases,cause,caused,causes,check,checks,common,could,does,doing,done,each,either,enough,even,every,ever,first,from,gets,give,gives,goes,have,having,here,however,important,into,issue,just,keep,kind,know,less,like,liked,line,lines,long,made,make,makes,many,more,most,much,must,name,need,needs,never,next,none,only,onto,other,others,over,plus,real,return,same,seem,seems,seen,sent,show,shows,side,since,some,sort,sorts,still,such,sure,take,takes,than,that,thanks,them,then,there,these,they,this,those,thus,time,times,tool,tools,turn,turns,until,upon,used,uses,using,very,want,wants,were,what,whatever,when,where,which,while,with,within,without,work,works,would,your"

# extract_keywords: stdin/$1 text → newline-separated top-K longest non-stopword tokens (≥4 chars).
extract_keywords() {
  local text="$1" k="${2:-3}"
  if [[ -z "$text" ]]; then return; fi
  printf '%s' "$text" \
    | tr '[:upper:]' '[:lower:]' \
    | tr -cs 'a-z0-9_-' '\n' \
    | awk -v stop="$STOPWORDS" -v k="$k" '
        BEGIN {
          n = split(stop, arr, ","); for (i=1; i<=n; i++) S[arr[i]] = 1
        }
        # Skip empty, short, all-numeric, and stopword tokens.
        length($0) >= 4 && !($0 in S) && !match($0, /^[0-9_-]+$/) {
          if (seen[$0]++) next
          # Emit "length<TAB>token" so we can sort by length desc.
          print length($0) "\t" $0
        }
      ' \
    | sort -rn -k1,1 \
    | awk -v k="$k" '{ print $2; if (++c >= k) exit }'
}

# rank_paths_by_token_overlap: given (tokens, candidate-grep-fn), return up
# to 20 paths sorted by # of distinct tokens matched (desc). Caller passes
# the corpus-scoping git-grep invocation as the second arg via shell function.
#
# Output: one path per line, sorted by token-overlap score desc (ties broken
# by lexicographic path order).
rank_paths_by_token_overlap_corpus() {
  local tokens="$1"   # newline-separated
  local scope="$2"    # "kb-wide" or "learnings-only"
  if [[ -z "$tokens" ]]; then return; fi
  local tmp
  tmp=$(mktemp)
  local token
  while IFS= read -r token; do
    [[ -z "$token" ]] && continue
    # Pathspec choice: directory prefix (no glob) covers BOTH top-level AND
    # subdir files. The original `'knowledge-base/**/*.md'` shape matched
    # only subdir files (git pathspec `**` requires intermediate dirs —
    # same gobwas trap as lefthook globs; see
    # `2026-03-21-lefthook-gobwas-glob-double-star.md`). For learnings/ at
    # this scale (~822 top-level, ~301 subdir) that meant the first bench
    # run searched only ~27% of the corpus.
    case "$scope" in
      kb-wide)
        git -C "$REPO_ROOT" grep -l -i -F -- "$token" -- 'knowledge-base/' \
          ':(exclude)knowledge-base/INDEX.md' ':(exclude,glob)**/archive/**' 2>/dev/null
        ;;
      learnings-only)
        git -C "$REPO_ROOT" grep -l -i -F -- "$token" -- 'knowledge-base/project/learnings/' \
          ':(exclude,glob)**/archive/**' 2>/dev/null
        ;;
    esac >> "$tmp"
  done <<< "$tokens"
  # Each match counts once. uniq -c gives "score path". Sort by score desc (awk NR<=20 avoids SIGPIPE).
  sort "$tmp" | uniq -c | sort -rn -k1,1 -k2,2 | awk 'NR <= 20 { $1=""; sub(/^ +/, ""); print }'
  rm -f "$tmp"
}

# rank_indexmd_by_token_overlap: tier-1 — score INDEX.md LINES (one per
# learning entry) by token-overlap, return their path targets (prefixed
# with `knowledge-base/` since INDEX.md uses domain-relative paths).
rank_indexmd_by_token_overlap() {
  local tokens="$1"
  if [[ -z "$tokens" ]] || [[ ! -f "$INDEX_PATH" ]]; then return; fi
  local tmp
  tmp=$(mktemp)
  local token
  while IFS= read -r token; do
    [[ -z "$token" ]] && continue
    # Match lines containing this token; extract the markdown link target.
    grep -i -F -- "$token" "$INDEX_PATH" 2>/dev/null \
      | sed -nE 's/.*\]\(([^)]+)\).*/\1/p' \
      | sed 's|^|knowledge-base/|' >> "$tmp"
  done <<< "$tokens"
  sort "$tmp" | uniq -c | sort -rn -k1,1 -k2,2 | awk 'NR <= 20 { $1=""; sub(/^ +/, ""); print }'
  rm -f "$tmp"
}

# rank_paths_min_rank: combined ranked list + candidate paths → 1-based min
# rank or "" if none of the candidates appear in top-20.
rank_paths_min_rank() {
  local combined="$1" source_path="$2" synced_paths_json="$3"
  local candidates=("$source_path")
  if [[ -n "$synced_paths_json" && "$synced_paths_json" != "[]" ]]; then
    while IFS= read -r p; do
      [[ -n "$p" ]] && candidates+=("$p")
    done < <(printf '%s' "$synced_paths_json" | jq -r '.[]?' 2>/dev/null || true)
  fi
  local i=0 min_rank=""
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    i=$((i+1))
    for cand in "${candidates[@]}"; do
      if [[ "$line" == "$cand" ]]; then
        if [[ -z "$min_rank" || "$i" -lt "$min_rank" ]]; then
          min_rank="$i"
        fi
      fi
    done
  done <<< "$combined"
  echo "${min_rank:-}"
}

# Sensitive-query regex (#4176). Value-shape-anchored AND prefix-anchored —
# refuses paraphrase forward when the query carries a credential-looking
# literal: assignment-operator + base64 blob, vendor key prefixes (Anthropic,
# OpenAI, GitHub, AWS, Stripe, Slack), JWT triple-blob, postgres dsn= prefix.
# Bare topic-keyword queries like "JWT token refresh" or "keypress event" do
# NOT match — the prefix anchors and assignment shape avoid blocking
# legitimate developer vocabulary. Historical bench guard retained for
# Stage 2 paraphrase benchmark reproducibility after ADR-337 retirement
# from plugins/soleur/skills/kb-search/SKILL.md (#13310).
SENSITIVE_QUERY_REGEX='((=|:)[[:space:]]*[a-zA-Z0-9+/]{16,}|sk-(ant-)?[a-zA-Z0-9_-]{20,}|sk_live_[a-zA-Z0-9]{20,}|pk_live_[a-zA-Z0-9]{20,}|rk_live_[a-zA-Z0-9]{20,}|ghp_[a-zA-Z0-9._~+/=-]{36}|gho_[a-zA-Z0-9._~+/=-]{36}|ghs_[a-zA-Z0-9._~+/=-]{36}|ghu_[a-zA-Z0-9._~+/=-]{36}|ghr_[a-zA-Z0-9._~+/=-]{36}|github_pat_[a-zA-Z0-9._~+/=-]{40,}|AKIA[0-9A-Z]{16}|ASIA[0-9A-Z]{16}|xox[abprs]-[a-zA-Z0-9-]{10,}|eyJ[A-Za-z0-9_-]{15,}\.[A-Za-z0-9_-]{15,}\.[A-Za-z0-9_.+/=-]{15,}|dsn=)'

# query_is_sensitive: returns 0 (match) when the query carries a credential-
# shaped literal, 1 otherwise. Case-insensitive.
query_is_sensitive() {
  local q="$1"
  grep -iEq "$SENSITIVE_QUERY_REGEX" <<<"$q"
}

# prime_query: the tokens and learnings-only ranking of ONE query, which kbsearch_rank (tier 2) and
# grep_rank both need. The Phase 3 loop primes each query once; any other caller primes on demand.
PRIMED_QUERY=""; PRIMED_TOKENS=""; PRIMED_RANKED=""
prime_query() {
  PRIMED_QUERY="$1"
  PRIMED_TOKENS=$(extract_keywords "$1" 3) || true
  PRIMED_RANKED=$(rank_paths_by_token_overlap_corpus "$PRIMED_TOKENS" learnings-only) || true
}

# kbsearch_rank: two-tier (INDEX.md title-match + corpus content-match) with
# token-overlap scoring. Tier-1 scoped to /learnings/ paths and capped at 8;
# tier-2 scoped to learnings-only and capped at 12. Total bounded by tier
# caps (8+12); no outer head -20 needed. See #4119 brainstorm/spec/plan.
#
# Stage 2 (#4176): when the combined tier-1+tier-2 unique-path count is < 5
# AND NO_PARAPHRASE != 1 AND the query is not sensitive-value-shaped, fan
# out 3 paraphrase variants via PROMPT_QUERY_PARAPHRASE and union-rank by
# the count of paraphrase-variants that hit each path. The 4 strings
# (original + 3 variants) each run the baseline two-tier path under their
# own per-tier 8+12 caps; the per-variant ranked lists are then merged into
# a single flat hit-count rerank capped at 20 (the cap-split metadata is
# lost at merge time — per-tier identity does not survive the union, by
# design — and 20 is the absolute ceiling on what kb-search returns).
kbsearch_rank() {
  local query="$1" source_path="$2" synced_paths_json="$3"
  if [[ -z "$query" ]]; then echo ""; return; fi
  local tokens tier1 tier2 combined
  [[ "$query" == "$PRIMED_QUERY" ]] || prime_query "$query"
  tokens="$PRIMED_TOKENS"
  if [[ -z "$tokens" ]]; then echo ""; return; fi
  # Tier 1: INDEX.md hits anchored to knowledge-base/project/learnings/ so a
  # future path like `sessions/learnings-retrospective/` cannot leak through.
  tier1=$(rank_indexmd_by_token_overlap "$tokens" \
    | awk '$0 ~ "(^|/)knowledge-base/project/learnings/" && ++n <= 8')
  tier2=$(awk 'NR <= 12' <<< "$PRIMED_RANKED")
  combined=$({ printf '%s\n' "$tier1"; printf '%s\n' "$tier2"; } \
    | awk 'NF && !seen[$0]++')

  # stage-2-paraphrase-union-v1: adaptive paraphrase pre-pass.
  local baseline_count
  baseline_count=$(awk 'NF { n++ } END { print n + 0 }' <<< "$combined")
  if (( baseline_count < 5 )) \
    && [[ "${NO_PARAPHRASE:-0}" != "1" ]] \
    && [[ -n "${ANTHROPIC_API_KEY:-}" ]] \
    && ! query_is_sensitive "$query"; then
    local variants v vtokens vtier1 vtier2 vcomb merged_paths
    variants=()
    local i
    for i in 1 2 3; do
      v=$(anthropic_paraphrase "$PROMPT_QUERY_PARAPHRASE" "$query")
      if [[ -n "$v" && "$v" != "(API_ERROR)" ]]; then
        # Dedupe variants by exact-string-match.
        local seen_var=0 existing
        for existing in "${variants[@]}"; do
          [[ "$existing" == "$v" ]] && { seen_var=1; break; }
        done
        (( seen_var == 0 )) && variants+=("$v")
      fi
    done
    if (( ${#variants[@]} == 0 )); then
      echo "kb-search: WARN — paraphrase generation failed: all 3 variants returned (API_ERROR) — falling back to baseline grep" >&2
    else
      merged_paths=$(mktemp)
      # Original query's combined hits + each variant's combined hits, one
      # path per line. uniq -c gives hit-count per path; sort -rn ranks.
      printf '%s\n' "$combined" | awk 'NF' >> "$merged_paths"
      for v in "${variants[@]}"; do
        vtokens=$(extract_keywords "$v" 3)
        [[ -z "$vtokens" ]] && continue
        vtier1=$(rank_indexmd_by_token_overlap "$vtokens" \
          | awk '$0 ~ "(^|/)knowledge-base/project/learnings/"' \
          | awk 'NR <= 8')
        vtier2=$(rank_paths_by_token_overlap_corpus "$vtokens" learnings-only | awk 'NR <= 12')
        vcomb=$({ printf '%s\n' "$vtier1"; printf '%s\n' "$vtier2"; } \
          | awk 'NF && !seen[$0]++')
        printf '%s\n' "$vcomb" | awk 'NF' >> "$merged_paths"
      done
      # Re-rank: count hits per path across original + variants, sort by
      # hit-count desc then lexicographic. Flat cap at 20 (per-tier 8/12
      # identity is lost at merge time — see comment above kbsearch_rank;
      # union-by-hit-count is the new ranking signal).
      combined=$(sort "$merged_paths" | uniq -c | sort -rn -k1,1 -k2,2 \
        | awk 'NR <= 20 { $1=""; sub(/^ +/, ""); print }')
      rm -f "$merged_paths"
    fi
  fi

  rank_paths_min_rank "$combined" "$source_path" "$synced_paths_json"
}

# grep_rank: learnings-only token-overlap retriever (no tier-1 INDEX.md).
grep_rank() {
  local query="$1" source_path="$2" synced_paths_json="$3"
  if [[ -z "$query" ]]; then echo ""; return; fi
  [[ "$query" == "$PRIMED_QUERY" ]] || prime_query "$query"
  if [[ -z "$PRIMED_TOKENS" ]]; then echo ""; return; fi
  rank_paths_min_rank "$PRIMED_RANKED" "$source_path" "$synced_paths_json"
}

# Hardcoded fixture-seed paths (Plan §3, fixture self-check).
#
# LOAD-BEARING BOUND (#6736): the fixed length of this array — 7 — is what keeps
# $FIXTURE_ROWS off the argv ceiling. It is accumulated one row per seed and ends up
# bound as `--argjson fixture_seeds "$FIXTURE_ROWS"` on the report jq near the end of
# this file, i.e. as ONE argv argument. The kernel caps a SINGLE argv argument at
# MAX_ARG_STRLEN = 131,072 B (verified by bisect on this host: 131,071 B passes,
# 131,072 B fails E2BIG) — NOT `getconf ARG_MAX`, which is 2,097,152 B here.
#
# At ~155 B/row these 7 seeds measure ~1.1 KB, well under 1% of MAX_ARG_STRLEN. That
# is why this site is NOT converted to --rawfile: the conversion would be pure churn.
# But the bound is the ARRAY LENGTH, not anything structural. If this list is ever made
# corpus-driven (e.g. globbing knowledge-base/project/learnings/, ~1,986 files today),
# $FIXTURE_ROWS lands around 308 KB and this jq dies with `Argument list too long`.
# Growing it to a few dozen seeds is fine; sourcing it from the corpus is not — spool it
# to a file and bind with `--rawfile … | fromjson` first (see plugins/soleur/scripts/domain-model-drift.sh).
FIXTURE_SEEDS=(
  "knowledge-base/project/learnings/2026-02-22-archiving-slug-extraction-must-match-branch-conventions.md"
  "knowledge-base/project/learnings/2026-03-05-bulk-yaml-frontmatter-migration-patterns.md"
  "knowledge-base/project/learnings/2026-04-14-plan-prescribed-test-framework-not-available.md"
  "knowledge-base/project/learnings/2026-03-21-kb-migration-verification-pitfalls.md"
  "knowledge-base/project/learnings/2026-03-12-directory-driven-content-discovery-frontmatter-parsing.md"
  "knowledge-base/project/learnings/2026-03-05-awk-scoping-yaml-frontmatter-shell.md"
  "knowledge-base/project/learnings/2026-03-06-disambiguation-budget-compounds-with-domain-size.md"
)

# ─── Stage 3 Hybrid Bench Helpers (#4206 / #12525) ──────────────────────────
list_corpus_paths() {
  local out="$1"
  assert_fixture_dir "$out"
  { find "$LEARNINGS_ROOT" -type f -name "*.md" -not -path "*/archive/*" -not -name "INDEX.md" 2>/dev/null || true; } \
    | awk -v pfx="${REPO_ROOT}/" '{ if (index($0, pfx) == 1) print substr($0, length(pfx) + 1); else print $0 }' \
    | LC_ALL=C sort > "$out"
}

# Deterministic sha256(seed + "\n" + rel_path) query sampler:
# always unions present FIXTURE_SEEDS up to exact min(K, N), searching the FULL corpus.
select_sample_paths() {
  local corpus_paths_file="$1" sample_size="$2" sample_seed="$3" out_file="$4"
  assert_fixture_dir "$out_file"
  local total
  total=$(wc -l < "$corpus_paths_file" | tr -d ' ')
  if [[ -z "$sample_size" ]] || (( sample_size >= total )); then
    cp "$corpus_paths_file" "$out_file"
    return 0
  fi
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$corpus_paths_file" "$sample_size" "$sample_seed" "$out_file" "${FIXTURE_SEEDS[@]}" <<'PYEOF'
import hashlib, sys
corpus_file, k, seed, out_file = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
seeds = set(sys.argv[5:])
with open(corpus_file, "r", encoding="utf-8") as fh:
    paths = [line.strip() for line in fh if line.strip()]
present_seeds = [p for p in paths if p in seeds]
rest = [p for p in paths if p not in seeds]
rest.sort(key=lambda p: (hashlib.sha256(f"{seed}\n{p}".encode("utf-8")).hexdigest(), p))
selected = present_seeds[:k]
if len(selected) < k:
    selected.extend(rest[: max(0, k - len(selected))])
selected.sort()
with open(out_file, "w", encoding="utf-8") as out:
    for p in selected:
        out.write(p + "\n")
PYEOF
  else
    "$NODE_BIN" -e '
      const fs = require("node:fs");
      const crypto = require("node:crypto");
      const [corpusFile, kStr, seed, outFile, ...seedList] = process.argv.slice(1);
      const k = Number(kStr);
      const seeds = new Set(seedList);
      const paths = fs.readFileSync(corpusFile, "utf8").split(/\r?\n/).filter(Boolean);
      const present = paths.filter((p) => seeds.has(p));
      const rest = paths
        .filter((p) => !seeds.has(p))
        .map((p) => ({ p, h: crypto.createHash("sha256").update(seed + "\n" + p).digest("hex") }))
        .sort((a, b) => (a.h < b.h ? -1 : a.h > b.h ? 1 : a.p < b.p ? -1 : a.p > b.p ? 1 : 0))
        .map((x) => x.p);
      const selected = present.slice(0, k);
      if (selected.length < k) selected.push(...rest.slice(0, Math.max(0, k - selected.length)));
      selected.sort();
      fs.writeFileSync(outFile, selected.join("\n") + (selected.length ? "\n" : ""), "utf8");
    ' "$corpus_paths_file" "$sample_size" "$sample_seed" "$out_file" "${FIXTURE_SEEDS[@]}"
  fi
}

# Non-vacuous type-checked cache coverage: returns 0 ONLY when selected set is non-empty
# AND every selected path has non-empty string .identity, .light, and .heavy fields.
check_paraphrase_cache_coverage() {
  local selected_paths_file="$1" cache_file="$2"
  if [[ ! -s "$selected_paths_file" || ! -s "$cache_file" ]]; then
    echo "999999"
    return 0
  fi
  local sel_json
  if [[ -n "${BENCH_WORK_TMP:-}" && -d "${BENCH_WORK_TMP:-}" ]]; then
    sel_json="$BENCH_WORK_TMP/sel-cov-$$.json"
  else
    sel_json=$(mktemp)
  fi
  jq -R . < "$selected_paths_file" | jq -s . > "$sel_json"
  local missing
  missing=$(jq -s --slurpfile s "$sel_json" '
    ($s[0] // []) as $sel
    | if ($sel | length) == 0 then 999999
      else
        (map(select(
          (.path | type == "string" and length > 0)
          and (.identity | type == "string" and length > 0)
          and (.light | type == "string" and length > 0)
          and (.heavy | type == "string" and length > 0)
        )) | map({(.path): true}) | add // {}) as $vset
        | ($sel | map(select($vset[.] != true)) | length)
      end
  ' < "$cache_file" 2>/dev/null || echo "999999")
  rm -f "$sel_json"
  echo "$missing"
}

# Single-jq Stage 3 gate evaluation with exact Wilson 95% lower bound (z=1.959963984540054).
compute_stage3_gate_json() {
  local r5_id_kb="$1" r5_lt_kb="$2" r5_hv_gr="$3"
  local r5_id_hyb="$4" r5_lt_hyb="$5" r5_hv_hyb="$6"
  local n_queries="$7" degraded_count="$8"
  jq -nc \
    --argjson r5_id_kb "$r5_id_kb" \
    --argjson r5_lt_kb "$r5_lt_kb" \
    --argjson r5_hv_gr "$r5_hv_gr" \
    --argjson r5_id_hyb "$r5_id_hyb" \
    --argjson r5_lt_hyb "$r5_lt_hyb" \
    --argjson r5_hv_hyb "$r5_hv_hyb" \
    --argjson n "$n_queries" \
    --argjson degraded "$degraded_count" '
    (1.959963984540054) as $z
    | ($z * $z) as $z2
    | (if $n <= 0 then 0
       else
         (($r5_hv_hyb + ($z2 / (2 * $n)) - $z * (((($r5_hv_hyb * (1 - $r5_hv_hyb)) + ($z2 / (4 * $n))) / $n) | sqrt))
          / (1 + ($z2 / $n)))
       end) as $ci_low
    | ($r5_id_hyb - $r5_id_kb) as $d_id
    | ($r5_lt_hyb - $r5_lt_kb) as $d_lt
    | ($r5_hv_hyb - $r5_hv_gr) as $gap_vg
    | {
        passed: (
          ($n > 0)
          and ($r5_hv_hyb >= 0.40)
          and ($d_id > -0.02)
          and ($d_lt > -0.02)
          and ($gap_vg > 0)
          and ($degraded == 0)
        ),
        r5_heavy_hybrid: $r5_hv_hyb,
        r5_heavy_ci95_low: (if $ci_low < 0 then 0 else $ci_low end),
        r5_identity_hybrid: $r5_id_hyb,
        r5_light_hybrid: $r5_lt_hyb,
        delta_identity: $d_id,
        delta_light: $d_lt,
        gap_hybrid_vs_grep: $gap_vg,
        degraded_count: $degraded
      }
  '
}

# Run kb-semantic-cli.mjs batch-bench ONCE over selected NDJSON queries (stdout-only capture),
# enforce exact row count, boolean .degraded, and (id,variant) integrity, then append to RANKS_NDJSON.
run_hybrid_batch_ranks() {
  local selected_paraphrases="$1" synced_map_file="$2" ranks_out="$3" expected_queries="$4"
  assert_fixture_dir "$ranks_out"
  local work_dir="${BENCH_WORK_TMP:-}"
  local in_ndjson out_ndjson err_log
  if [[ -n "$work_dir" && -d "$work_dir" ]]; then
    in_ndjson="$work_dir/hybrid-in-$$.ndjson"
    out_ndjson="$work_dir/hybrid-out-$$.ndjson"
    err_log="$work_dir/hybrid-err-$$.log"
  else
    in_ndjson=$(mktemp)
    out_ndjson=$(mktemp)
    err_log=$(mktemp)
  fi

  # Build 3 * expected_queries NDJSON input rows in a single jq pass.
  jq -c '
    . as $row
    | ["identity", "light", "heavy"][] as $v
    | ($row[$v] // "") as $q
    | { id: $row.path, variant: $v, query: (if $q == "(API_ERROR)" then "" else $q end) }
  ' < "$selected_paraphrases" > "$in_ndjson"

  local cli_args=("$HYBRID_CLI" "batch-bench" "--workspace" "$REPO_ROOT" "--scope" "learnings" "--limit" "20" "--strict-semantic")
  [[ -n "$HYBRID_MODEL" ]] && cli_args+=("--model" "$HYBRID_MODEL")
  [[ -n "$HYBRID_MODEL_DIR" ]] && cli_args+=("--model-dir" "$HYBRID_MODEL_DIR")
  [[ -n "$HYBRID_RRF_K" ]] && cli_args+=("--rrf-k" "$HYBRID_RRF_K")
  [[ -n "$HYBRID_W_LEX" ]] && cli_args+=("--w-lex" "$HYBRID_W_LEX")
  [[ -n "$HYBRID_W_VEC" ]] && cli_args+=("--w-vec" "$HYBRID_W_VEC")

  local cli_rc=0
  "$NODE_BIN" --no-warnings=ExperimentalWarning "${cli_args[@]}" < "$in_ndjson" > "$out_ndjson" 2>"$err_log" || cli_rc=$?
  if (( cli_rc != 0 )); then
    echo "error: hybrid batch-bench failed (rc=$cli_rc):" >&2
    cat "$err_log" >&2
    rm -f "$in_ndjson" "$out_ndjson" "$err_log"
    return 1
  fi

  local expected_rows=$(( 3 * expected_queries ))
  local actual_rows
  actual_rows=$(wc -l < "$out_ndjson" | tr -d ' ')
  if (( actual_rows != expected_rows )); then
    echo "error: hybrid batch-bench row count mismatch (got $actual_rows, expected $expected_rows)" >&2
    rm -f "$in_ndjson" "$out_ndjson" "$err_log"
    return 1
  fi

  # Verify exact (id, variant) parity and boolean .degraded on every emitted row.
  if ! jq -se --slurpfile exp <(jq -s 'map("\(.id)\u0000\(.variant)") | sort' < "$in_ndjson") '
    (all(.[]; (.degraded | type) == "boolean"))
    and ((map("\(.id)\u0000\(.variant)") | sort) == $exp[0])
  ' < "$out_ndjson" >/dev/null 2>&1; then
    echo "error: hybrid batch-bench output rows failed (id,variant)/degraded schema check" >&2
    rm -f "$in_ndjson" "$out_ndjson" "$err_log"
    return 1
  fi

  HYBRID_DEGRADED_COUNT=$(jq -s 'map(select(.degraded == true)) | length' < "$out_ndjson")

  # Score all batch-bench rows in one jq pass using identical min-rank synced_to semantics.
  jq -c --slurpfile sm "$synced_map_file" '
    ($sm[0] // {}) as $smap
    | .id as $src
    | ([ $src ] + ($smap[$src] // [])) as $cands
    | (.paths // []) as $plist
    | ([ range(0; $plist | length) as $idx | select(($cands | index($plist[$idx])) != null) | ($idx + 1) ] | min // null) as $rk
    | { path: $src, intensity: .variant, retriever: "hybrid", rank: $rk }
  ' < "$out_ndjson" >> "$ranks_out"

  rm -f "$in_ndjson" "$out_ndjson" "$err_log"
  return 0
}

# ─── Phase 4: metric aggregation ────────────────────────────────────────────
# Compute hit@5/hit@10/RR from rank string ("" or 1..20). jq does the corpus-
# wide aggregation; bash drives the per-row math here just to keep memory low.
rank_metrics() {
  local rank="$1" h5=0 h10=0 rr="0"
  if [[ -n "$rank" ]]; then
    if (( rank <= 5  )); then h5=1; fi
    if (( rank <= 10 )); then h10=1; fi
    rr=$(awk -v r="$rank" 'BEGIN { printf "%.6f", 1.0 / r }')
  fi
  echo "$h5 $h10 $rr"
}

classify_unfindable_cause() {
  # Cause categories for a learning unfindable at heavy paraphrase via
  # kb-search emulator. Inputs:
  #   $1 fm:        "yes" if file has YAML frontmatter
  #   $2 ps:        "yes" if file has a ## Problem section
  #   $3 grep_rank: rank under bare grep retriever (number or empty)
  # Resolution order (first match wins):
  #   missing-frontmatter — no frontmatter → description fallback chain
  #     starts at ## Problem / # Title / first-500
  #   content-shape       — has frontmatter but no ## Problem section
  #   retriever-miss      — has both, AND bare grep found it (so file is
  #     well-shaped and the bug is the kb-search emulator's two-tier strategy
  #     pushing tier-1 INDEX.md hits over content matches)
  #   unknown             — has both AND bare grep also missed (paraphrase
  #     drifted too far from any shared tokens)
  local fm="$1" ps="$2" grep_rank="${3:-}"
  if [[ "$fm" != "yes" ]]; then echo "missing-frontmatter"; return; fi
  if [[ "$ps" != "yes" ]]; then echo "content-shape"; return; fi
  if [[ -n "$grep_rank" ]]; then echo "retriever-miss"; return; fi
  echo "unknown"
}

determine_bucket() {
  local r5="$1"
  if awk -v r="$r5" 'BEGIN { exit !(r+0 >= 0.7) }'; then echo "vindicate"; return; fi
  if awk -v r="$r5" 'BEGIN { exit !(r+0 >= 0.4) }'; then echo "surface-rewrites"; return; fi
  echo "reopen-rag"
}

# ─── Phase 5: output artifact generation ────────────────────────────────────
build_close_comment_line() {
  local bucket="$1" r5="$2" learning_path="$3"
  case "$bucket" in
    vindicate)
      echo "gh issue close 4043 --comment \"R@5(heavy, kb-search)=${r5} ≥ 0.7. Vindicates 2026-04-07 file-based-retrieval decision. See ${learning_path}.\""
      ;;
    surface-rewrites)
      echo "gh issue close 4043 --comment \"R@5(heavy, kb-search)=${r5} ∈ [0.4, 0.7). Surfacing worst-N slug/frontmatter rewrites as a follow-up. See ${learning_path}.\""
      ;;
    reopen-rag)
      echo "gh issue close 4043 --comment \"R@5(heavy, kb-search)=${r5} < 0.4. Reopening the 2026-04-07 RAG/embeddings decision. See ${learning_path}.\""
      ;;
  esac
}

# ─── --self-test mode ───────────────────────────────────────────────────────
SELF_TEST_PASS=0
SELF_TEST_FAIL=0
SELF_TEST_TOTAL=0
TMP_ROOT=""

st_assert() {
  local label="$1" expected="$2" actual="$3"
  SELF_TEST_TOTAL=$((SELF_TEST_TOTAL+1))
  if [[ "$expected" == "$actual" ]]; then
    SELF_TEST_PASS=$((SELF_TEST_PASS+1))
    echo "  PASS: $label"
  else
    SELF_TEST_FAIL=$((SELF_TEST_FAIL+1))
    echo "  FAIL: $label"
    echo "    expected: $expected"
    echo "    actual:   $actual"
  fi
}

st_assert_contains() {
  local label="$1" needle="$2" haystack="$3"
  SELF_TEST_TOTAL=$((SELF_TEST_TOTAL+1))
  if [[ "$haystack" == *"$needle"* ]]; then
    SELF_TEST_PASS=$((SELF_TEST_PASS+1))
    echo "  PASS: $label"
  else
    SELF_TEST_FAIL=$((SELF_TEST_FAIL+1))
    echo "  FAIL: $label"
    echo "    needle:   $needle"
    echo "    haystack: $haystack"
  fi
}

st_write() {
  local path="$1"; shift
  mkdir -p "$(dirname "$path")"
  printf '%s\n' "$@" > "$path"
}

# st_make_recording_curl <path> <counter> <argv-log> <stdin-log>: the self-test's mock curl.
# Cycles through three distinct paraphrases (lexically overlapping the orm-target.md corpus),
# bumping the counter file on every call, and RECORDS what the real curl would have exposed:
# every argument (NUL-separated, so a newline in -d cannot forge a boundary, with a
# CALL-END record closing each call) and, when the call asks for a config on stdin
# (`--config -` / `-K -`), the stdin bytes. Those two logs are how the key-off-argv rows prove
# WHERE the credential went: a mock that only answered could not tell an argv header from a
# stdin one. The body carries `"type":"text"` because the reader selects the text block by type
# (#8392); without it every paraphrase read as empty and the call as an API error.
st_make_recording_curl() {
  local path="$1" counter argv_log stdin_log
  # %q-quote every path interpolated into the generated body: a TMPDIR holding a quote, a dollar sign or a
  # backtick otherwise breaks the stub (it exits without recording), which reads as a failing Stage 2 row.
  counter="$(printf '%q' "$2")"; argv_log="$(printf '%q' "$3")"; stdin_log="$(printf '%q' "$4")"
  cat > "$path" <<STUB
#!/usr/bin/env bash
COUNTER_FILE=${counter}
[[ -f "\$COUNTER_FILE" ]] || echo 0 > "\$COUNTER_FILE"
idx=\$(cat "\$COUNTER_FILE")
echo \$((idx + 1)) > "\$COUNTER_FILE"
printf '%s\0' "\$@" >> ${argv_log}
printf 'CALL-END\0' >> ${argv_log}
_prev=""
for _a in "\$@"; do
  if [[ ( "\$_prev" == "--config" || "\$_prev" == "-K" ) && "\$_a" == "-" ]]; then
    cat >> ${stdin_log}
  fi
  _prev="\$_a"
done
case \$((idx % 3)) in
  0) phrase='database connection pool exhaustion under burst load' ;;
  1) phrase='transaction allocation timeout when concurrency exceeds maximum' ;;
  2) phrase='TimeoutError on queries during pool saturation' ;;
esac
# The bench's anthropic_paraphrase strips newlines + writes the __HTTP_STATUS__ trailer; mimic it.
printf '{"content":[{"type":"text","text":"%s"}],"stop_reason":"end_turn"}\n' "\$phrase"
printf '__HTTP_STATUS__:200\n'
STUB
  chmod +x "$path"
}

# self_test_flooding_pathology: synthesized regression test for the cap-20
# displacement bug that motivated #4119. 30 non-learning "session state"
# entries flood INDEX.md tier-1 for the keyword "schema drift". Under the
# pre-fix kbsearch_rank these displace the single matching learning out of
# the cap-20. Under the fix (cap-split 8/12 + tier-1 learnings scope) the
# target is recovered. cq-test-fixtures-synthesized-only.
self_test_flooding_pathology() {
  local KB_ROOT="$TMP_ROOT/kb-flood"
  mkdir -p "$KB_ROOT/knowledge-base/project/learnings" \
           "$KB_ROOT/knowledge-base/project/sessions"
  st_write "$KB_ROOT/knowledge-base/project/learnings/target.md" \
    '---' 'category: migrations' '---' '# Schema Drift Reasoning' \
    'discussing schema drift across pinned migrations.'
  local i
  for i in $(seq 1 30); do
    st_write "$KB_ROOT/knowledge-base/project/sessions/session-state-${i}.md" \
      "# Session State Schema Drift Notes ${i}" "Session $i unrelated content."
  done
  {
    echo '# Knowledge Base Index'; echo
    for i in $(seq 1 30); do
      echo "- [Session State Schema Drift Notes ${i}](project/sessions/session-state-${i}.md)"
    done
    echo '- [Schema Drift Reasoning](project/learnings/target.md)'
  } > "$KB_ROOT/knowledge-base/INDEX.md"
  (cd "$KB_ROOT" && git init -q && git add -A \
    && git -c user.email=t@t -c user.name=t commit -q -m fixture)
  local prev_repo="$REPO_ROOT" prev_idx="$INDEX_PATH"
  REPO_ROOT="$KB_ROOT"; INDEX_PATH="$KB_ROOT/knowledge-base/INDEX.md"
  local rk
  rk=$(kbsearch_rank "schema drift" "knowledge-base/project/learnings/target.md" "[]")
  SELF_TEST_TOTAL=$((SELF_TEST_TOTAL+1))
  if [[ -n "$rk" && "$rk" -le 8 ]]; then
    SELF_TEST_PASS=$((SELF_TEST_PASS+1))
    echo "  PASS: flood-pathology: kbsearch_rank finds target despite 30 noise titles (rank=$rk)"
  else
    SELF_TEST_FAIL=$((SELF_TEST_FAIL+1))
    echo "  FAIL: flood-pathology: kbsearch_rank lost target (rank=${rk:-null})"
  fi
  REPO_ROOT="$prev_repo"; INDEX_PATH="$prev_idx"
}

# self_test_paraphrase_prepass: synthesized fixture for Stage 2 (#4176).
# Target learning uses canonical engineering vocabulary; query uses zero
# lexical overlap. Baseline kbsearch_rank MUST return null (negative
# control). Stage 2's union-of-paraphrases rank MUST recover the target
# at rank ≤ 8. Until PROMPT_QUERY_PARAPHRASE + union logic ship, assertion
# 2 fails by design (this is the RED state). cq-test-fixtures-synthesized-only.
self_test_paraphrase_prepass() {
  local KB_ROOT="$TMP_ROOT/kb-paraphrase"
  mkdir -p "$KB_ROOT/knowledge-base/project/learnings"
  st_write "$KB_ROOT/knowledge-base/project/learnings/orm-target.md" \
    '---' 'category: performance-issues' 'tags: [n+1]' '---' \
    '' '# ORM N+1 query under burst load' '' \
    'database connection pool exhaustion under burst load occurs when transaction allocation rate exceeds the configured maximum, producing TimeoutError on subsequent queries.'
  {
    echo '# Knowledge Base Index'; echo
    echo '- [ORM N+1 query under burst load](project/learnings/orm-target.md)'
  } > "$KB_ROOT/knowledge-base/INDEX.md"
  (cd "$KB_ROOT" && git init -q && git add -A \
    && git -c user.email=t@t -c user.name=t commit -q -m fixture)
  local prev_repo="$REPO_ROOT" prev_idx="$INDEX_PATH"
  REPO_ROOT="$KB_ROOT"; INDEX_PATH="$KB_ROOT/knowledge-base/INDEX.md"

  # Query has zero lexical overlap with content tokens. extract_keywords
  # drops <4-char tokens and stopwords; remaining tokens (saturating, workers)
  # do NOT appear in the corpus content (which uses "pool", "connection",
  # "exhaustion", "burst", "load", "transaction", "allocation"). Stage 2
  # paraphrase variants are required to bridge.
  local query="ORM saturating workers"
  local target="knowledge-base/project/learnings/orm-target.md"

  # Assertion 1 (negative control): kbsearch_rank with paraphrase explicitly
  # disabled via NO_PARAPHRASE=1 MUST return rank=null on this zero-overlap
  # query. At Phase 1 (no Stage 2 logic) this trivially passes because the
  # function has no paraphrase path. At Phase 2 GREEN, NO_PARAPHRASE=1 must
  # short-circuit Stage 2 and preserve the null baseline. This anchors the
  # `--no-paraphrase` opt-out behavior in CI.
  local rk_base
  rk_base=$(NO_PARAPHRASE=1 kbsearch_rank "$query" "$target" "[]")
  SELF_TEST_TOTAL=$((SELF_TEST_TOTAL+1))
  if [[ -z "$rk_base" ]]; then
    SELF_TEST_PASS=$((SELF_TEST_PASS+1))
    echo "  PASS: paraphrase-prepass: NO_PARAPHRASE=1 baseline returns null on zero-overlap query (negative control)"
  else
    SELF_TEST_FAIL=$((SELF_TEST_FAIL+1))
    echo "  FAIL: paraphrase-prepass: NO_PARAPHRASE=1 baseline unexpectedly hit (rank=$rk_base); fixture is not zero-overlap"
  fi

  # Assertion 2: Stage 2 union-of-paraphrases MUST recover the target at
  # rank ≤ 8. At Phase 1 (no Stage 2 logic) this fails by design — the
  # function returns null. At Phase 2 GREEN, the < 5 baseline-hits trigger
  # fires, 3 paraphrase variants are generated via PROMPT_QUERY_PARAPHRASE,
  # and the union-by-path rank recovers the target.
  #
  # CURL_BIN is overridden by a stub that returns THREE DISTINCT paraphrases
  # (cycled via a tmp counter file) so the dedupe-by-exact-string-match branch
  # in kbsearch_rank's variant loop is actually exercised — three different
  # canonical phrasings, each lexically overlapping the orm-target.md corpus
  # content. ANTHROPIC_API_KEY is supplied locally for the kbsearch_rank
  # `[[ -n "${ANTHROPIC_API_KEY:-}" ]]` gate; restored to its prior state
  # post-test even when the operator had a real key set (the previous
  # `export` shape would have forwarded a real key into subsequent self-test
  # cases). cq-test-fixtures-synthesized-only.
  local stub_curl="$KB_ROOT/stub-curl.sh"
  local stub_counter="$KB_ROOT/stub-curl-counter"
  local stub_argv="$KB_ROOT/stub-curl-argv" stub_stdin="$KB_ROOT/stub-curl-stdin"
  st_make_recording_curl "$stub_curl" "$stub_counter" "$stub_argv" "$stub_stdin"

  local rk_stage2 prev_curl_bin="$CURL_BIN"
  local prev_api_key_was_set=0 prev_api_key=""
  if [[ -n "${ANTHROPIC_API_KEY+x}" ]]; then
    prev_api_key_was_set=1
    prev_api_key="$ANTHROPIC_API_KEY"
  fi
  CURL_BIN="$stub_curl"
  ANTHROPIC_API_KEY="stub-key-self-test"
  rk_stage2=$(kbsearch_rank "$query" "$target" "[]")
  CURL_BIN="$prev_curl_bin"
  if (( prev_api_key_was_set == 1 )); then
    ANTHROPIC_API_KEY="$prev_api_key"
  else
    unset ANTHROPIC_API_KEY
  fi

  SELF_TEST_TOTAL=$((SELF_TEST_TOTAL+1))
  if [[ -n "$rk_stage2" && "$rk_stage2" -le 8 ]]; then
    SELF_TEST_PASS=$((SELF_TEST_PASS+1))
    echo "  PASS: paraphrase-prepass: Stage 2 union-of-paraphrases recovers target (rank=$rk_stage2)"
  else
    SELF_TEST_FAIL=$((SELF_TEST_FAIL+1))
    echo "  FAIL: paraphrase-prepass: Stage 2 union-of-paraphrases lost target (rank=${rk_stage2:-null})"
  fi

  # ── api-key off argv (argv-bearer sweep S2, D7): the same recorded run says where the key went ──
  # The key is a synthetic constant. Verdicts are compared, never echoed.
  local st_argv="" st_stdin="" st_calls=0
  [[ -s "$stub_argv" ]] && st_argv=$(tr '\0' '\n' < "$stub_argv")
  [[ -s "$stub_stdin" ]] && st_stdin=$(cat "$stub_stdin")
  [[ -f "$stub_counter" ]] && st_calls=$(cat "$stub_counter")
  st_assert "api-key: precondition: the recording curl saw at least one call (else every row below is vacuous)" \
    "true" "$([[ "$st_calls" =~ ^[0-9]+$ ]] && (( st_calls >= 1 )) && echo true || echo false)"
  st_assert "api-key: --disable is the FIRST argument of the first call" \
    "--disable" "$(head -n 1 <<<"$st_argv")"
  st_assert "api-key: --noproxy '*' is present on every call (calls=$st_calls)" \
    "$st_calls" "$(grep -cxF -- '--noproxy' <<<"$st_argv" || true)"
  # The VALUE of --noproxy, not just its presence: `--noproxy example.invalid` keeps the word and lets
  # ALL_PROXY/HTTPS_PROXY redirect the credentialed request. Counted as `--noproxy` immediately
  # followed by the one-character argument `*`, once per call.
  st_assert "api-key: --noproxy is followed by exactly '*' on every call (calls=$st_calls)" \
    "$st_calls" "$(awk '$0 == "--noproxy" { if ((getline nxt) > 0 && nxt == "*") c++ } END { print c + 0 }' <<<"$st_argv")"
  # The stdin config is fed by a process substitution, never `printf | curl`. Read from the function's
  # own definition (`declare -f` drops comments, so a comment spelling either form cannot satisfy or
  # trip it). The pipe form is not observable from a mock here (anthropic_paraphrase swallows the
  # producer's 141 behind `|| true`), so this is a structural pin; compound-promote.test.sh T12 is the
  # behavioural twin for the same property in its sibling call site.
  local st_fdef; st_fdef=$(declare -f anthropic_paraphrase)
  st_assert "api-key: the stdin config is a process substitution (1) and nothing is piped into the curl command (0)" \
    "1:0" "$(grep -cF -- '--config - < <(printf' <<<"$st_fdef" || true):$(grep -cE -- '\| *"\$CURL_BIN"' <<<"$st_fdef" || true)"
  st_assert "api-key: no x-api-key header is an argument of any call" \
    "0" "$(grep -cF -- 'x-api-key' <<<"$st_argv" || true)"
  st_assert "api-key: the key bytes are in no argument of any call" \
    "0" "$(grep -cF -- 'stub-key-self-test' <<<"$st_argv" || true)"
  st_assert "api-key: every call delivered the key as a stdin config header (calls=$st_calls)" \
    "$st_calls" "$(grep -cxF -- 'header = "x-api-key: stub-key-self-test"' <<<"$st_stdin" || true)"
  st_assert "api-key: the request body is still a -d argument (payload capture intact)" \
    "true" "$([[ "$st_argv" == *$'\n-d\n'* ]] && echo true || echo false)"
  # The WHOLE recorded argv of EVERY call, not the prefix pinned above (the exactness
  # check-deploy-script-parity.test.sh C15b applies): a prefix pin stays green when `-k` (TLS
  # verification off), `-L` (follow redirects with the credential) or `http://` (the key in cleartext)
  # is added after it. Only the -d body (non-secret corpus text) is masked; the endpoint is a LITERAL,
  # not $ANTHROPIC_ENDPOINT, so a scheme/host change in the script is caught. The log is NUL-delimited
  # with a CALL-END sentinel per call. Verdict is a count, never the argv (a drift could carry the key).
  local st_us=$'\x1f' st_tok st_cur="" st_mask=0 st_exact=0 st_seen=0 st_want
  st_want="--disable${st_us}--noproxy${st_us}*${st_us}-sS${st_us}-w${st_us}"'\n__HTTP_STATUS__:%{http_code}'"${st_us}https://api.anthropic.com/v1/messages${st_us}-H${st_us}anthropic-version: 2023-06-01${st_us}-H${st_us}content-type: application/json${st_us}-d${st_us}<-d body>${st_us}--config${st_us}-${st_us}"
  if [[ -s "$stub_argv" ]]; then
    while IFS= read -r -d '' st_tok; do
      if [[ "$st_tok" == "CALL-END" ]]; then
        st_seen=$((st_seen + 1))
        [[ "$st_cur" == "$st_want" ]] && st_exact=$((st_exact + 1))
        st_cur=""; st_mask=0
        continue
      fi
      if (( st_mask )); then st_tok="<-d body>"; st_mask=0
      elif [[ "$st_tok" == "-d" ]]; then st_mask=1; fi
      st_cur+="$st_tok$st_us"
    done < "$stub_argv"
  fi
  st_assert "api-key: every call's recorded argv is EXACTLY the pinned transport set (no -k / -L / http:// can be added; calls=$st_calls)" \
    "$st_calls:$st_calls" "$st_seen:$st_exact"

  REPO_ROOT="$prev_repo"; INDEX_PATH="$prev_idx"
}

# self_test_api_key_guard (argv-bearer sweep S2, D7): a key outside the token class is refused,
# value-free, BEFORE any call, and the refusal is never folded into "(API_ERROR)".
#   * main path: `bash $0 --confirm` with a hostile key exits 1 with exactly one marker, before
#     Phase 1 starts, with zero calls made (the primary guard);
#   * function path: anthropic_paraphrase called directly with a hostile key returns 3 with the
#     marker and prints nothing on stdout (the last-resort guard: a bare "(API_ERROR)" here
#     would be the silent conversion this refusal exists to prevent);
#   * must-pass: a realistic key shape is accepted and delivered intact.
self_test_api_key_guard() {
  local gdir="$TMP_ROOT/key-guard"
  mkdir -p "$gdir"
  local curl_g="$gdir/curl" cnt="$gdir/counter" alog="$gdir/argv" slog="$gdir/stdin"
  st_make_recording_curl "$curl_g" "$cnt" "$alog" "$slog"
  local marker_base="SOLEUR_CREDENTIAL_REFUSED script=learning-retrieval-bench reason="
  local -a keys=('has space' 'quo"te' 'back\slash' 'semi;colon' 'dollar$x' "sq'uote"
                 $'tab\tkey' $'new\nzzline77' $'inj\nurl = "http://evil.invalid"' $'ctl\001key' $'del\177key')
  local -a want=(token_shape token_shape token_shape token_shape token_shape token_shape
                 control_char control_char control_char control_char control_char)
  local i rc out err n_main=0 n_fn=0 prev_curl="$CURL_BIN" prev_key_set=0 prev_key=""
  if [[ -n "${ANTHROPIC_API_KEY+x}" ]]; then prev_key_set=1; prev_key="$ANTHROPIC_API_KEY"; fi
  for i in "${!keys[@]}"; do
    # -- main path
    rm -f "$cnt" "$alog" "$slog"
    rc=0
    out=$(ANTHROPIC_API_KEY="${keys[$i]}" CURL_BIN="$curl_g" bash "$0" --confirm --corpus-count-override 150 2>&1) || rc=$?
    st_assert "api-key guard [$i] main path: exit code is 1" "1" "$rc"
    st_assert "api-key guard [$i] main path: exactly one marker (${want[$i]})" \
      "1" "$(grep -cxF -- "${marker_base}${want[$i]}" <<<"$out" || true)"
    st_assert "api-key guard [$i] main path: refused before Phase 1 started" \
      "0" "$(grep -cF -- 'Phase 1:' <<<"$out" || true)"
    st_assert "api-key guard [$i] main path: zero curl calls" \
      "false" "$([[ -e "$cnt" ]] && echo true || echo false)"
    st_assert "api-key guard [$i] main path: not folded into (API_ERROR)" \
      "0" "$(grep -cF -- '(API_ERROR)' <<<"$out" || true)"
    n_main=$((n_main+1))
    # -- function path (the last-resort guard)
    rm -f "$cnt" "$alog" "$slog"
    rc=0; err="$gdir/err"
    CURL_BIN="$curl_g" ANTHROPIC_API_KEY="${keys[$i]}" out=$(anthropic_paraphrase "$PROMPT_LIGHT" "passage" 2>"$err") || rc=$?
    st_assert "api-key guard [$i] function path: returns 3" "3" "$rc"
    st_assert "api-key guard [$i] function path: prints nothing on stdout (no (API_ERROR))" "" "$out"
    st_assert "api-key guard [$i] function path: exactly one marker (${want[$i]})" \
      "1" "$(grep -cxF -- "${marker_base}${want[$i]}" "$err" || true)"
    st_assert "api-key guard [$i] function path: zero curl calls" \
      "false" "$([[ -e "$cnt" ]] && echo true || echo false)"
    n_fn=$((n_fn+1))
  done
  # A row floor cannot see a loop that runs zero times; these counters can.
  st_assert "api-key guard: inner counter: every hostile key ran on the main path" "${#keys[@]}" "$n_main"
  st_assert "api-key guard: inner counter: every hostile key ran on the function path" "${#keys[@]}" "$n_fn"
  st_assert "api-key guard: inner counter: every key has an expected reason" "${#keys[@]}" "${#want[@]}"

  # Cache-hit rerun (--cache-paraphrases <non-empty file>): require_api_key is skipped there, but Phase 3
  # still calls anthropic_paraphrase whenever a key is set, so the shape guard must run on this path
  # too. A guard moved under `if (( WILL_NEED_API_KEY == 1 ))` would pass every main-path row above (none
  # of them passes a cache file) and let a hostile key reach the stdin config on exactly this rerun.
  # `timeout` bounds the mutant: unguarded, the run proceeds into the real corpus instead of refusing.
  local cache_f="$gdir/cache.ndjson" n_cache=0 ci
  local -a tmo=(); if command -v timeout >/dev/null 2>&1; then tmo=(timeout 120); fi
  assert_fixture_dir "$gdir"
  printf '{"path":"x","light":"a","heavy":"b"}\n' > "$cache_f"
  local -a ckeys=('has space' $'inj\nurl = "http://evil.invalid"')
  local -a cwant=(token_shape control_char)
  for ci in "${!ckeys[@]}"; do
    rm -f "$cnt" "$alog" "$slog"
    rc=0
    out=$(ANTHROPIC_API_KEY="${ckeys[$ci]}" CURL_BIN="$curl_g" ${tmo[@]+"${tmo[@]}"} bash "$0" --confirm --corpus-count-override 150 --cache-paraphrases "$cache_f" 2>&1) || rc=$?
    st_assert "api-key guard [cache-hit $ci]: exit code is 1" "1" "$rc"
    st_assert "api-key guard [cache-hit $ci]: exactly one marker (${cwant[$ci]})" \
      "1" "$(grep -cxF -- "${marker_base}${cwant[$ci]}" <<<"$out" || true)"
    st_assert "api-key guard [cache-hit $ci]: refused before Phase 1 started" \
      "0" "$(grep -cF -- 'Phase 1:' <<<"$out" || true)"
    st_assert "api-key guard [cache-hit $ci]: zero curl calls" \
      "false" "$([[ -e "$cnt" ]] && echo true || echo false)"
    n_cache=$((n_cache+1))
  done
  st_assert "api-key guard: inner counter: every hostile key ran on the cache-hit path" "${#ckeys[@]}" "$n_cache"

  # Must-pass, not the canonical: a realistic key shape goes through, intact, on stdin.
  rm -f "$cnt" "$alog" "$slog"
  local real_shape='sk-ant-api03-Ab_Cd.Ef~Gh+Ij/Kl=-0123456789' resp
  rc=0
  resp=$(CURL_BIN="$curl_g" ANTHROPIC_API_KEY="$real_shape" anthropic_paraphrase "$PROMPT_LIGHT" "passage" 2>/dev/null) || rc=$?
  st_assert "api-key guard must-pass: a realistic key shape is accepted (rc 0)" "0" "$rc"
  st_assert "api-key guard must-pass: the call returned a paraphrase, not (API_ERROR)" \
    "database connection pool exhaustion under burst load" "$resp"
  st_assert "api-key guard must-pass: the key is delivered intact on stdin" \
    "header = \"x-api-key: $real_shape\"" "$(cat "$slog" 2>/dev/null)"
  st_assert "api-key guard must-pass: the key is in no argument" \
    "0" "$(tr '\0' '\n' < "$alog" | grep -cF -- "$real_shape" || true)"

  CURL_BIN="$prev_curl"
  if (( prev_key_set == 1 )); then ANTHROPIC_API_KEY="$prev_key"; else unset ANTHROPIC_API_KEY; fi
}

self_test() {
  TMP_ROOT="$(mktemp -d)"
  trap 'rm -rf "$TMP_ROOT"' EXIT

  echo "== self-test (synthesized fixtures only — cq-test-fixtures-synthesized-only) =="

  # Hermeticity: the verdict must not depend on the caller's environment, and the self-test never
  # reaches the network. An exported NO_PARAPHRASE=1 (the production kill switch) would switch off
  # the Stage 2 rows (173 passed / 4 failed), and an exported ANTHROPIC_API_KEY would let
  # kbsearch_rank pass its key gate and invoke the real curl with the caller's key. Rows that need a
  # key or a curl set their own locally and restore to THIS baseline. CURL_BIN defaults to a stub that
  # records the call and fails, so a row that forgets to stub curl is reported below instead of
  # calling out. scripts/learning-retrieval-bench.test.sh pins all three.
  NO_PARAPHRASE=0
  HYBRID=0
  SAMPLE_SIZE=""
  SAMPLE_SEED="stage1-2026-12-01"
  METRICS_ONLY=0
  HYBRID_MODEL=""
  HYBRID_MODEL_DIR=""
  HYBRID_RRF_K=""
  HYBRID_W_LEX=""
  HYBRID_W_VEC=""
  HYBRID_CLI="$SCRIPT_DIR_BENCH/../plugins/soleur/lib/kb-semantic-cli.mjs"
  NODE_BIN="node"
  OUTPUT_DIR="$TMP_ROOT/out"
  LEARNINGS_ROOT="$TMP_ROOT/learnings"
  INDEX_PATH="$TMP_ROOT/INDEX.md"
  unset ANTHROPIC_API_KEY
  ST_LEAK_LOG="$TMP_ROOT/curl-leaked-calls"
  : > "$ST_LEAK_LOG"
  CURL_BIN="$TMP_ROOT/curl-fail-closed"
  # %q: the log path is shell-quoted into the generated body, so a TMPDIR holding a quote, a dollar sign
  # or a backtick cannot break the stub (which would exit non-zero without logging and blind the row).
  printf '%s\n' '#!/usr/bin/env bash' "printf 'call\\n' >> $(printf '%q' "$ST_LEAK_LOG")" 'exit 99' > "$CURL_BIN"
  chmod +x "$CURL_BIN"

  # ── AC2-a: full frontmatter + ## Problem → ground-truth = problem body ────
  st_write "$TMP_ROOT/a.md" \
    '---' \
    'title: foo' \
    'description: a description from frontmatter' \
    '---' \
    '' \
    '# Title' \
    '' \
    '## Problem' \
    '' \
    'This is the problem body.' \
    '' \
    '## Solution' \
    '' \
    'Solution text.'
  local got
  got="$(extract_frontmatter_description "$TMP_ROOT/a.md")"
  st_assert "AC2-a: frontmatter description picked first" "a description from frontmatter" "$got"
  got="$(classify_extraction "$TMP_ROOT/a.md")"
  st_assert "AC2-a: classifier reports description" "description" "$got"

  # ── AC2-b: empty description: falls through to ## Problem ─────────────────
  st_write "$TMP_ROOT/b.md" \
    '---' \
    'title: foo' \
    'description:' \
    '---' \
    '' \
    '## Problem' \
    'Problem body of B.' \
    '' \
    '## Solution' \
    'sol'
  got="$(extract_ground_truth "$TMP_ROOT/b.md")"
  st_assert_contains "AC2-b: ground-truth falls through to problem body" "Problem body of B." "$got"
  got="$(classify_extraction "$TMP_ROOT/b.md")"
  st_assert "AC2-b: classifier reports problem_section" "problem_section" "$got"

  # ── AC2-b': ## Problem is the file's TERMINAL section → last line preserved ──
  # Pre-fix regression: `sed '/^## Problem$/,/^## /p | sed 1d;$d'` dropped the
  # body's last line when no following `## ` heading existed. See
  # pattern-recognition review of PR #4045 (P1-3).
  st_write "$TMP_ROOT/b-terminal.md" \
    '---' \
    'title: foo' \
    'description:' \
    '---' \
    '' \
    '## Problem' \
    '' \
    'First line of problem body.' \
    'Last line of problem body (terminal section).'
  got="$(extract_problem_section "$TMP_ROOT/b-terminal.md")"
  st_assert_contains "AC2-b': terminal ## Problem preserves first line" "First line of problem body." "$got"
  st_assert_contains "AC2-b': terminal ## Problem preserves last line"  "Last line of problem body (terminal section)." "$got"

  # ── AC2-c: ## Problem absent → falls through to # Title paragraph ─────────
  st_write "$TMP_ROOT/c.md" \
    '---' \
    'title: foo' \
    'description:' \
    '---' \
    '' \
    '# A Title Here' \
    '' \
    'First paragraph after the title.' \
    '' \
    'Second paragraph.'
  got="$(extract_ground_truth "$TMP_ROOT/c.md")"
  st_assert_contains "AC2-c: ground-truth uses title paragraph" "First paragraph after the title." "$got"
  got="$(classify_extraction "$TMP_ROOT/c.md")"
  st_assert "AC2-c: classifier reports title_paragraph" "title_paragraph" "$got"

  # ── AC2-d: all sections absent → first-500-chars fallback ─────────────────
  st_write "$TMP_ROOT/d.md" \
    'Just raw text body, no frontmatter, no headings.' \
    'Another line of body.'
  got="$(extract_ground_truth "$TMP_ROOT/d.md")"
  st_assert_contains "AC2-d: first-500 fallback picks raw body" "Just raw text body" "$got"
  got="$(classify_extraction "$TMP_ROOT/d.md")"
  st_assert "AC2-d: classifier reports first_500" "first_500" "$got"

  # ── AC2-e: synced_to: scalar form parsed as 1-element array ───────────────
  st_write "$TMP_ROOT/e.md" \
    '---' \
    'title: foo' \
    'synced_to: skill-name-one' \
    '---' \
    '' \
    '# Title' \
    'body'
  got="$(extract_synced_to "$TMP_ROOT/e.md")"
  st_assert "AC2-e: scalar synced_to → JSON array of 1" '["skill-name-one"]' "$got"

  # ── AC2-f: synced_to: list-dash form parsed as 2-element array ────────────
  st_write "$TMP_ROOT/f.md" \
    '---' \
    'title: foo' \
    'synced_to:' \
    '  - first-skill' \
    '  - second-skill' \
    'next_key: bar' \
    '---' \
    '' \
    '# Title' \
    'body'
  got="$(extract_synced_to "$TMP_ROOT/f.md")"
  st_assert "AC2-f: list-dash synced_to → JSON array of 2" '["first-skill","second-skill"]' "$got"

  # ── AC2-g: mid-body `---` horizontal rule NOT misparsed as frontmatter ────
  st_write "$TMP_ROOT/g.md" \
    '---' \
    'title: foo' \
    'description: real description' \
    '---' \
    '' \
    '# Title' \
    '' \
    'Body paragraph.' \
    '' \
    '---' \
    '' \
    'After horizontal rule.'
  got="$(extract_frontmatter_description "$TMP_ROOT/g.md")"
  st_assert "AC2-g: mid-body --- does not confuse frontmatter parser" "real description" "$got"
  # Also verify that the awk c<2 stop on extract_first_500 doesn't blow up.
  got="$(has_frontmatter "$TMP_ROOT/g.md")"
  st_assert "AC2-g: file with frontmatter detected as such" "yes" "$got"

  # ── Bonus h: inline-bracket synced_to → array (real-world shape) ──────────
  st_write "$TMP_ROOT/h.md" \
    '---' \
    'title: foo' \
    'synced_to: [test-browser, deploy]' \
    '---' \
    '' \
    '# Title' \
    'body'
  got="$(extract_synced_to "$TMP_ROOT/h.md")"
  st_assert "bonus-h: inline-bracket synced_to parsed" '["test-browser","deploy"]' "$got"

  # ── Cost-gate ceiling test: --corpus-count-override 5000 exceeds $5 ──────
  # (Just exercise estimate_cost_usd directly; the integration check is below.)
  local cost
  cost="$(estimate_cost_usd 5000)"
  # 5000 × (0.0010 + 0.0015) × 1.10 = $13.75
  st_assert "cost-gate: 5000-file estimate exceeds ceiling" "13.7500" "$cost"

  # ── grep -F -- shell-safety: query with $(...) and -e is literal ─────────
  # Build a fake learnings root + INDEX that contains the literal substring
  # the query should match. Confirm no shell expansion fires.
  local SAFE_ROOT="$TMP_ROOT/safety"
  mkdir -p "$SAFE_ROOT/knowledge-base/project/learnings"
  # ALWAYS_GREEN_MARK is a recognizable string; if grep ever returns 0, the
  # safety contract is intact (literal match worked).
  printf '%s\n' 'This contains $(rm -rf ~) and -e foo and ALWAYS_GREEN_MARK literally.' \
    > "$SAFE_ROOT/knowledge-base/project/learnings/safety.md"
  # Confirm the literal query maps to a positive grep -F match. We use the
  # awk-style escape pattern in-script: -F -- "$query".
  local q='$(rm -rf ~) and -e foo'
  if grep -F -- "$q" "$SAFE_ROOT/knowledge-base/project/learnings/safety.md" >/dev/null 2>&1; then
    SELF_TEST_TOTAL=$((SELF_TEST_TOTAL+1)); SELF_TEST_PASS=$((SELF_TEST_PASS+1))
    echo "  PASS: grep -F -- shell-safety: literal match w/o shell expansion"
  else
    SELF_TEST_TOTAL=$((SELF_TEST_TOTAL+1)); SELF_TEST_FAIL=$((SELF_TEST_FAIL+1))
    echo "  FAIL: grep -F -- shell-safety"
  fi
  # And confirm the literal home directory was not deleted (paranoia gate).
  if [[ -d "$HOME" ]]; then
    SELF_TEST_TOTAL=$((SELF_TEST_TOTAL+1)); SELF_TEST_PASS=$((SELF_TEST_PASS+1))
    echo "  PASS: \$HOME survives query expansion"
  else
    SELF_TEST_TOTAL=$((SELF_TEST_TOTAL+1)); SELF_TEST_FAIL=$((SELF_TEST_FAIL+1))
    echo "  FAIL: \$HOME removed (catastrophic shell expansion)"
  fi

  # ── Newline-strip: simulated multi-line paraphrase becomes single line ───
  # Exercise the tr pipeline directly (the same one anthropic_paraphrase uses).
  local multi=$'line one\nline two\nline three'
  local stripped
  stripped="$(printf '%s' "$multi" | tr -d '\n\r' | tr -s ' ')"
  st_assert "newline-strip: \\n→<space>, single line out" "line oneline twoline three" "$stripped"

  # ── Bucket determination thresholds ──────────────────────────────────────
  st_assert "bucket: 0.85 → vindicate"        "vindicate"        "$(determine_bucket 0.85)"
  st_assert "bucket: 0.55 → surface-rewrites" "surface-rewrites" "$(determine_bucket 0.55)"
  st_assert "bucket: 0.20 → reopen-rag"       "reopen-rag"       "$(determine_bucket 0.20)"
  st_assert "bucket: exactly 0.7 → vindicate" "vindicate"        "$(determine_bucket 0.7)"
  st_assert "bucket: exactly 0.4 → surface-rewrites" "surface-rewrites" "$(determine_bucket 0.4)"

  # ── rank_metrics: rank 1 → h5=1 h10=1 RR=1.0; rank "" → all zero ─────────
  st_assert "rank_metrics: rank=1"  "1 1 1.000000" "$(rank_metrics 1)"
  st_assert "rank_metrics: rank=5"  "1 1 0.200000" "$(rank_metrics 5)"
  st_assert "rank_metrics: rank=6"  "0 1 0.166667" "$(rank_metrics 6)"
  st_assert "rank_metrics: rank=11" "0 0 0.090909" "$(rank_metrics 11)"
  st_assert "rank_metrics: rank=''" "0 0 0"        "$(rank_metrics "")"

  # ── classify_unfindable_cause ─────────────────────────────────────────────
  st_assert "cause: no-fm → missing-frontmatter"     "missing-frontmatter" "$(classify_unfindable_cause "" "")"
  st_assert "cause: fm+no-ps → content-shape"        "content-shape"        "$(classify_unfindable_cause "yes" "")"
  st_assert "cause: fm+ps+grep-miss → unknown"       "unknown"              "$(classify_unfindable_cause "yes" "yes" "")"
  st_assert "cause: fm+ps+grep-found → retriever-miss" "retriever-miss"     "$(classify_unfindable_cause "yes" "yes" "3")"

  # ── build_close_comment_line embeds bucket + verbatim gh issue close ─────
  got="$(build_close_comment_line vindicate 0.83 knowledge-base/project/learnings/2026-05-19-retrieval-diagnostic-findings.md)"
  st_assert_contains "close-line: vindicate format" "gh issue close 4043 --comment" "$got"
  st_assert_contains "close-line: vindicate cites learning path" "2026-05-19-retrieval-diagnostic-findings.md" "$got"

  # ── extract_keywords: deterministic top-K longest non-stopword tokens ─────
  got="$(extract_keywords "The quick brown fox jumps over the lazy dog using react-resizable-panels" 3 | tr '\n' ',' | sed 's/,$//')"
  # Longest non-stopword tokens ≥4 chars: "react-resizable-panels"(22), "quick"(5), "brown"(5), "jumps"(5), "lazy"(4)
  # Top-3 longest: react-resizable-panels, quick|brown|jumps (tie at 5; awk sort -rn is stable on tie → first-seen wins)
  st_assert_contains "extract_keywords: longest token wins"  "react-resizable-panels" "$got"
  st_assert_contains "extract_keywords: returns 3 tokens"    "," "$got"  # at least 2 commas → 3 tokens
  # Stopword exclusion ("the", "over") + short-token exclusion ("fox", "dog" both <4)
  got="$(extract_keywords "the the the and and a" 3)"
  st_assert "extract_keywords: pure-stopword input → empty" "" "$got"
  # Numeric-only tokens dropped
  got="$(extract_keywords "1234 5678 schema migration backfill" 3 | tr '\n' ',' | sed 's/,$//')"
  st_assert_contains "extract_keywords: numeric-only tokens dropped" "migration" "$got"
  st_assert_contains "extract_keywords: keeps schema" "schema" "$got"
  case ",$got," in *",1234,"*) SELF_TEST_FAIL=$((SELF_TEST_FAIL+1)); SELF_TEST_TOTAL=$((SELF_TEST_TOTAL+1)); echo "  FAIL: numeric 1234 leaked into tokens";;
                   *) SELF_TEST_PASS=$((SELF_TEST_PASS+1)); SELF_TEST_TOTAL=$((SELF_TEST_TOTAL+1)); echo "  PASS: numeric-only tokens NOT in output";;
  esac

  # ── Token-overlap retriever: end-to-end with synthesized mini-corpus ──────
  local KB_ROOT="$TMP_ROOT/kb"
  mkdir -p "$KB_ROOT/knowledge-base/project/learnings"
  st_write "$KB_ROOT/knowledge-base/project/learnings/alpha.md" \
    '---' \
    'description: pinned migration causes drift in production' \
    '---' \
    '# Alpha Migration' \
    'When you apply a pinned migration the downstream schema drifts.'
  st_write "$KB_ROOT/knowledge-base/project/learnings/beta.md" \
    '---' \
    'description: stopword stuffing in a beta retrieval test' \
    '---' \
    '# Beta Lookup' \
    'beta covers retrieval lookups across the corpus.'
  st_write "$KB_ROOT/knowledge-base/project/learnings/gamma.md" \
    '---' \
    'description: workflow gate enforces compounding learning capture' \
    '---' \
    '# Gamma Compounding' \
    'workflow gate ensures every solution compounds into a learning file.'
  # gitify the kb so `git grep` works
  (cd "$KB_ROOT" && git init -q && git add -A && git -c user.email=t@t -c user.name=t commit -q -m "fixture")
  st_write "$KB_ROOT/knowledge-base/INDEX.md" \
    '# Knowledge Base Index' \
    '' \
    '- [Alpha Migration](project/learnings/alpha.md)' \
    '- [Beta Lookup](project/learnings/beta.md)' \
    '- [Gamma Compounding](project/learnings/gamma.md)'

  # Run our retrievers against the mini-corpus by re-exporting paths.
  local prev_repo="$REPO_ROOT" prev_idx="$INDEX_PATH"
  REPO_ROOT="$KB_ROOT"; INDEX_PATH="$KB_ROOT/knowledge-base/INDEX.md"
  (cd "$KB_ROOT" && git add -A && git -c user.email=t@t -c user.name=t commit -q --amend --no-edit)

  # Query "pinned migration drift" — should match alpha first via token overlap
  local rk
  rk="$(kbsearch_rank "pinned migration drift" "knowledge-base/project/learnings/alpha.md" "[]")"
  st_assert "token-overlap: alpha findable at rank 1 via kbsearch" "1" "$rk"

  # Query "retrieval lookups corpus" — should match beta
  rk="$(kbsearch_rank "retrieval lookups corpus" "knowledge-base/project/learnings/beta.md" "[]")"
  st_assert "token-overlap: beta findable via kbsearch" "1" "$rk"

  # Paraphrase-style query (light) — synonym substitution should still find alpha
  rk="$(grep_rank "applying a pinned migration triggers drift" "knowledge-base/project/learnings/alpha.md" "[]")"
  if [[ -n "$rk" && "$rk" -le 5 ]]; then
    SELF_TEST_TOTAL=$((SELF_TEST_TOTAL+1)); SELF_TEST_PASS=$((SELF_TEST_PASS+1))
    echo "  PASS: grep_rank: synonym-substituted query finds alpha (rank=$rk)"
  else
    SELF_TEST_TOTAL=$((SELF_TEST_TOTAL+1)); SELF_TEST_FAIL=$((SELF_TEST_FAIL+1))
    echo "  FAIL: grep_rank: synonym-substituted query missed alpha (rank=$rk)"
  fi

  # Empty / pure-stopword query → null rank (not crash)
  rk="$(kbsearch_rank "the and a" "knowledge-base/project/learnings/alpha.md" "[]")"
  st_assert "token-overlap: pure-stopword query → null rank" "" "$rk"

  # min-rank semantics with synced_to: synthesize a second file containing alpha's tokens
  st_write "$KB_ROOT/knowledge-base/project/learnings/alpha-mirror.md" \
    '---' \
    'description: pinned migration drift mirror filing' \
    '---' \
    '# Alpha Mirror' \
    'a sibling filing about pinned migration drift.'
  (cd "$KB_ROOT" && git add -A && git -c user.email=t@t -c user.name=t commit -q -m "mirror")
  rk="$(kbsearch_rank "pinned migration drift" "knowledge-base/project/learnings/alpha.md" '["knowledge-base/project/learnings/alpha-mirror.md"]')"
  if [[ -n "$rk" && "$rk" -le 5 ]]; then
    SELF_TEST_TOTAL=$((SELF_TEST_TOTAL+1)); SELF_TEST_PASS=$((SELF_TEST_PASS+1))
    echo "  PASS: min-rank synced_to: best position across both filings (rank=$rk)"
  else
    SELF_TEST_TOTAL=$((SELF_TEST_TOTAL+1)); SELF_TEST_FAIL=$((SELF_TEST_FAIL+1))
    echo "  FAIL: min-rank synced_to (rank=$rk)"
  fi

  REPO_ROOT="$prev_repo"; INDEX_PATH="$prev_idx"

  # ── Bug-1 regression: jq null-rank construction emits a row ───────────────
  # The pre-fix shape silently dropped null-rank rows from ranks.ndjson. The
  # post-fix shape uses --argjson rank null and ALWAYS emits exactly one row.
  local row_null row_num
  row_null=$(jq -nc --arg path "x" --arg intensity "heavy" --arg retriever "kbsearch" --argjson rank null \
    '{path:$path,intensity:$intensity,retriever:$retriever,rank:$rank}')
  row_num=$(jq -nc --arg path "x" --arg intensity "heavy" --arg retriever "kbsearch" --argjson rank 7 \
    '{path:$path,intensity:$intensity,retriever:$retriever,rank:$rank}')
  st_assert "bug-1 fix: null-rank row emitted" '{"path":"x","intensity":"heavy","retriever":"kbsearch","rank":null}' "$row_null"
  st_assert "bug-1 fix: numeric-rank row emitted" '{"path":"x","intensity":"heavy","retriever":"kbsearch","rank":7}' "$row_num"

  # ── Cost-gate integration: --corpus-count-override 5000 --confirm exits ≠0 ─
  local rc=0
  bash "$0" --confirm --corpus-count-override 5000 2>"$TMP_ROOT/err.log" >"$TMP_ROOT/out.log" || rc=$?
  if (( rc != 0 )) && grep -q "exceeds" "$TMP_ROOT/err.log"; then
    SELF_TEST_TOTAL=$((SELF_TEST_TOTAL+1)); SELF_TEST_PASS=$((SELF_TEST_PASS+1))
    echo "  PASS: cost-gate integration: rc=$rc + 'exceeds' on stderr"
  else
    SELF_TEST_TOTAL=$((SELF_TEST_TOTAL+1)); SELF_TEST_FAIL=$((SELF_TEST_FAIL+1))
    echo "  FAIL: cost-gate integration (rc=$rc, stderr=$(cat "$TMP_ROOT/err.log"))"
  fi

  # ── Flooding-pathology regression (#4119): cap-20 displacement under noise ──
  self_test_flooding_pathology

  # ── Paraphrase pre-pass (#4176 Stage 2): union-of-paraphrases recovers zero-overlap target ──
  self_test_paraphrase_prepass

  # ── Anthropic key shape guard + key-off-argv (argv-bearer sweep S2, D7) ──
  self_test_api_key_guard

  # ── Stage 3 hybrid gate + cache coverage + deterministic sampler (Guard 4) ──
  local st_g4_dir="$TMP_ROOT/g4"
  assert_fixture_dir "$st_g4_dir"
  mkdir -p "$st_g4_dir"
  BENCH_WORK_TMP="$st_g4_dir"
  # 1. Empty selected paths must NEVER return 0 coverage
  : > "$st_g4_dir/empty-sel.txt"
  printf '{"path":"a.md","identity":"id","light":"x","heavy":"y"}\n' > "$st_g4_dir/ok-cache.ndjson"
  st_assert "G4: empty corpus never yields vacuous 0 cache coverage" "999999" \
    "$(check_paraphrase_cache_coverage "$st_g4_dir/empty-sel.txt" "$st_g4_dir/ok-cache.ndjson")"
  # 2. Null .light/.heavy or missing .identity field in cache is NOT counted as valid coverage
  printf 'a.md\n' > "$st_g4_dir/one-sel.txt"
  printf '{"path":"a.md","identity":"id","light":null,"heavy":"y"}\n' > "$st_g4_dir/null-cache.ndjson"
  st_assert "G4: null .light field counts as 1 missing path" "1" \
    "$(check_paraphrase_cache_coverage "$st_g4_dir/one-sel.txt" "$st_g4_dir/null-cache.ndjson")"
  printf '{"path":"a.md","light":"x","heavy":"y"}\n' > "$st_g4_dir/noid-cache.ndjson"
  st_assert "G4: missing .identity field counts as 1 missing path" "1" \
    "$(check_paraphrase_cache_coverage "$st_g4_dir/one-sel.txt" "$st_g4_dir/noid-cache.ndjson")"
  st_assert "G4: valid string .identity/.light/.heavy yields 0 missing" "0" \
    "$(check_paraphrase_cache_coverage "$st_g4_dir/one-sel.txt" "$st_g4_dir/ok-cache.ndjson")"
  # 3. Deterministic sampler includes present FIXTURE_SEEDS and caps to exact K
  {
    printf '%s\n' "${FIXTURE_SEEDS[0]}"
    for _si in 01 02 03 04 05 06 07 08 09; do
      printf 'knowledge-base/project/learnings/synth-%s.md\n' "$_si"
    done
  } | LC_ALL=C sort > "$st_g4_dir/corpus-paths.txt"
  select_sample_paths "$st_g4_dir/corpus-paths.txt" 5 "seed-a" "$st_g4_dir/sample-a1.txt"
  select_sample_paths "$st_g4_dir/corpus-paths.txt" 5 "seed-a" "$st_g4_dir/sample-a2.txt"
  st_assert "G4: deterministic sampler produces exact K=5 rows" "5" "$(wc -l < "$st_g4_dir/sample-a1.txt" | tr -d ' ')"
  st_assert "G4: deterministic sampler is reproducible" "0" "$(cmp -s "$st_g4_dir/sample-a1.txt" "$st_g4_dir/sample-a2.txt" && echo 0 || echo 1)"
  st_assert "G4: deterministic sampler unions present FIXTURE_SEEDS" "1" "$(grep -cF "${FIXTURE_SEEDS[0]}" "$st_g4_dir/sample-a1.txt" || true)"
  # 4. stage3_gate pass and every single failure conjunct
  st_assert "G4: stage3_gate passes when all thresholds met" "true" \
    "$(compute_stage3_gate_json 0.80 0.65 0.30 0.81 0.66 0.45 1500 0 | jq -r '.passed')"
  st_assert "G4: stage3_gate fails when n == 0" "false" \
    "$(compute_stage3_gate_json 0.80 0.65 0.30 0.81 0.66 0.45 0 0 | jq -r '.passed')"
  st_assert "G4: stage3_gate fails when r5_heavy_hybrid < 0.40" "false" \
    "$(compute_stage3_gate_json 0.80 0.65 0.30 0.81 0.66 0.35 1500 0 | jq -r '.passed')"
  st_assert "G4: stage3_gate fails when degraded_count > 0" "false" \
    "$(compute_stage3_gate_json 0.80 0.65 0.30 0.81 0.66 0.55 1500 1 | jq -r '.passed')"
  st_assert "G4: stage3_gate fails when heavy>=0.40 but delta_identity <= -0.02" "false" \
    "$(compute_stage3_gate_json 0.80 0.65 0.30 0.77 0.66 0.50 1500 0 | jq -r '.passed')"
  st_assert "G4: stage3_gate fails when delta_light <= -0.02" "false" \
    "$(compute_stage3_gate_json 0.80 0.65 0.30 0.81 0.62 0.50 1500 0 | jq -r '.passed')"
  st_assert "G4: stage3_gate fails when gap_hybrid_vs_grep <= 0" "false" \
    "$(compute_stage3_gate_json 0.80 0.65 0.55 0.81 0.66 0.50 1500 0 | jq -r '.passed')"

  # ── Hermeticity: no row reached the fail-closed default curl ──
  st_assert "hermeticity: no row invoked the fail-closed default CURL_BIN" "0" "$(wc -l < "$ST_LEAK_LOG" | tr -d ' ')"

  echo
  echo "== summary: PASS=$SELF_TEST_PASS  FAIL=$SELF_TEST_FAIL  TOTAL=$SELF_TEST_TOTAL =="
  if (( SELF_TEST_PASS + SELF_TEST_FAIL != SELF_TEST_TOTAL )); then
    printf 'FATAL: accounting conservation violated (PASS=%s + FAIL=%s != TOTAL=%s)\n' \
      "$SELF_TEST_PASS" "$SELF_TEST_FAIL" "$SELF_TEST_TOTAL" >&2
    exit 2
  fi
  if (( SELF_TEST_FAIL > 0 )); then
    exit 1
  fi
  # anti-vacuity floor: a self-test whose case calls were deleted or short-circuited reports
  # PASS=0 FAIL=0 and exits 0 above. Declared on the line IMMEDIATELY above the `if`, and a
  # lower bound (never -eq) so adding a row is not a spurious failure.
  ST_MIN_ASSERTIONS=192
  if (( SELF_TEST_TOTAL < ST_MIN_ASSERTIONS )); then
    printf 'FATAL: anti-vacuity floor breached (TOTAL=%s < %s) -- cases did not dispatch\n' \
      "$SELF_TEST_TOTAL" "$ST_MIN_ASSERTIONS" >&2
    exit 2
  fi
  exit 0
}

# ─── main driver ────────────────────────────────────────────────────────────
if (( SELF_TEST == 1 )); then
  require_deps
  # self-test does NOT require ANTHROPIC_API_KEY (no live API in default mode).
  self_test
fi

require_deps
require_worktree
# Under --hybrid, compare against pure Stage 1 lexical kbsearch (no Stage 2 Haiku calls).
if (( HYBRID == 1 )); then
  NO_PARAPHRASE=1
fi

# Single trap-owned scratch dir for main driver (preserving user --cache-paraphrases).
BENCH_WORK_TMP=$(mktemp -d)
assert_fixture_dir "$BENCH_WORK_TMP"
trap 'rm -rf "$BENCH_WORK_TMP"' EXIT
CORPUS_PATHS_FILE="$BENCH_WORK_TMP/corpus-paths.txt"
SELECTED_PATHS_FILE="$BENCH_WORK_TMP/selected-paths.txt"
CORPUS_NDJSON="$BENCH_WORK_TMP/corpus.ndjson"
SYNCED_MAP_FILE="$BENCH_WORK_TMP/synced-map.json"
SELECTED_PARAPHRASES="$BENCH_WORK_TMP/selected-paraphrases.ndjson"
RANKS_NDJSON="$BENCH_WORK_TMP/ranks.ndjson"
if [[ -n "$CACHE_PARAPHRASES" ]]; then
  PARAPHRASES_NDJSON="$CACHE_PARAPHRASES"
else
  PARAPHRASES_NDJSON="$BENCH_WORK_TMP/paraphrases.ndjson"
fi

# Cost gate fires BEFORE API-key check so an informational run on a workstation
# without the key still prints estimates.
N="$(count_corpus)"
if [[ -z "$CORPUS_COUNT_OVERRIDE" ]]; then
  if ! [[ "$N" =~ ^[0-9]+$ ]] || (( N < 100 )) || (( N > 5000 )); then
    echo "error: corpus count out of sanity range [100..5000]: N=$N" >&2
    exit 1
  fi
fi

list_corpus_paths "$CORPUS_PATHS_FILE"
ACTUAL_CORPUS_COUNT=$(wc -l < "$CORPUS_PATHS_FILE" | tr -d ' ')
select_sample_paths "$CORPUS_PATHS_FILE" "$SAMPLE_SIZE" "$SAMPLE_SEED" "$SELECTED_PATHS_FILE"
SAMPLED_QUERY_COUNT=$(wc -l < "$SELECTED_PATHS_FILE" | tr -d ' ')

# Verify non-vacuous type-checked paraphrase cache coverage BEFORE phase0_cost_gate & WILL_NEED_API_KEY.
PARAPHRASE_CACHE_HIT=0
CACHE_COVERAGE="999999"
if [[ -n "$CACHE_PARAPHRASES" && -s "$PARAPHRASES_NDJSON" ]]; then
  CACHE_COVERAGE="$(check_paraphrase_cache_coverage "$SELECTED_PATHS_FILE" "$PARAPHRASES_NDJSON")"
  if [[ "$CACHE_COVERAGE" == "0" ]]; then
    PARAPHRASE_CACHE_HIT=1
  fi
fi

if (( PARAPHRASE_CACHE_HIT == 1 )); then
  API_COST_N=0
  COST="0.0000"
else
  if [[ -n "$SAMPLE_SIZE" ]] && (( SAMPLED_QUERY_COUNT > 0 )) && [[ -z "$CORPUS_COUNT_OVERRIDE" ]]; then
    API_COST_N="$SAMPLED_QUERY_COUNT"
  else
    API_COST_N="$N"
  fi
  COST="$(estimate_cost_usd "$API_COST_N")"
fi
phase0_cost_gate "$API_COST_N" "$COST"

if (( CONFIRM == 0 )); then
  echo
  echo "Informational mode (no --confirm). Exiting 0."
  echo "Re-run with --confirm to execute the full bench (~50 min, ~\$${COST})."
  exit 0
fi

WILL_NEED_API_KEY=1
if (( PARAPHRASE_CACHE_HIT == 1 )); then
  WILL_NEED_API_KEY=0
fi
if (( WILL_NEED_API_KEY == 1 )); then
  require_api_key
fi
# Shape guard, in the MAIN shell and BEFORE the first anthropic_paraphrase call.
refuse_malformed_api_key

# ─── Phase 1: corpus indexing ──────────────────────────────────────────────
echo "Phase 1: indexing corpus → $CORPUS_NDJSON (full_corpus=$ACTUAL_CORPUS_COUNT, sampled_queries=$SAMPLED_QUERY_COUNT)"
build_corpus_index "$CORPUS_NDJSON" "$SELECTED_PATHS_FILE"

# Extraction stats
HAS_FM_COUNT=$(jq -r 'select(.has_frontmatter == "yes")' < "$CORPUS_NDJSON" | jq -s 'length')
HAS_PS_COUNT=$(jq -r 'select(.has_problem_section == "yes")' < "$CORPUS_NDJSON" | jq -s 'length')
INDEXED_COUNT=$(jq -s 'length' < "$CORPUS_NDJSON")
TOTAL_COUNT="$ACTUAL_CORPUS_COUNT"
if (( TOTAL_COUNT == 0 )); then TOTAL_COUNT="$INDEXED_COUNT"; fi
HAS_FM_PCT=$(awk -v a="$HAS_FM_COUNT" -v b="$INDEXED_COUNT" 'BEGIN { if (b==0) print 0; else printf "%.4f", a/b }')
HAS_PS_PCT=$(awk -v a="$HAS_PS_COUNT" -v b="$INDEXED_COUNT" 'BEGIN { if (b==0) print 0; else printf "%.4f", a/b }')
echo "  has_frontmatter=$HAS_FM_COUNT/$INDEXED_COUNT  has_problem_section=$HAS_PS_COUNT/$INDEXED_COUNT"

# Fallback distribution
FALLBACK_DESC=0; FALLBACK_PROB=0; FALLBACK_TITLE=0; FALLBACK_500=0
while IFS= read -r rel; do
  case "$(classify_extraction "$REPO_ROOT/$rel")" in
    description)      FALLBACK_DESC=$((FALLBACK_DESC+1)) ;;
    problem_section)  FALLBACK_PROB=$((FALLBACK_PROB+1)) ;;
    title_paragraph)  FALLBACK_TITLE=$((FALLBACK_TITLE+1)) ;;
    first_500)        FALLBACK_500=$((FALLBACK_500+1)) ;;
  esac
done < <(jq -r '.path' < "$CORPUS_NDJSON")

# ─── Phase 2: paraphrase generation ────────────────────────────────────────
API_CALLS=0; API_RETRIES=0; API_ERRORS=0
i=0

if (( PARAPHRASE_CACHE_HIT == 1 )); then
  echo "Phase 2: paraphrase cache HIT ($PARAPHRASES_NDJSON covers all $SAMPLED_QUERY_COUNT selected files) — skipping Anthropic calls."
else
  if [[ -n "$CACHE_PARAPHRASES" && -s "$PARAPHRASES_NDJSON" ]]; then
    echo "Phase 2: paraphrase cache PARTIAL ($CACHE_COVERAGE files missing) — regenerating from scratch."
  fi
  echo "Phase 2: paraphrase generation (sync, $SAMPLED_QUERY_COUNT selected queries)"
  : > "$PARAPHRASES_NDJSON"
  while IFS= read -r line; do
    i=$((i+1))
    rel="$(echo "$line" | jq -r '.path')"
    gt="$(echo "$line" | jq -r '.ground_truth')"
    if [[ -z "$gt" ]]; then
      light="(API_ERROR)"; heavy="(API_ERROR)"
      API_ERRORS=$((API_ERRORS+2))
    else
      light="$(anthropic_paraphrase "$PROMPT_LIGHT" "$gt")"
      API_CALLS=$((API_CALLS+1))
      [[ "$light" == "(API_ERROR)" ]] && API_ERRORS=$((API_ERRORS+1))
      heavy="$(anthropic_paraphrase "$PROMPT_HEAVY" "$gt")"
      API_CALLS=$((API_CALLS+1))
      [[ "$heavy" == "(API_ERROR)" ]] && API_ERRORS=$((API_ERRORS+1))
    fi
    jq -nc \
      --arg path "$rel" \
      --arg identity "$gt" \
      --arg light "$light" \
      --arg heavy "$heavy" \
      '{path:$path, identity:$identity, light:$light, heavy:$heavy}' \
      >> "$PARAPHRASES_NDJSON"
    if (( i % 50 == 0 )); then
      echo "  progress: $i/$SAMPLED_QUERY_COUNT"
    fi
  done < "$CORPUS_NDJSON"
fi

# ─── Phase 3: retriever lookup ─────────────────────────────────────────────
# Filter valid paraphrases strictly to SELECTED_PATHS_FILE (blocks superset cache bleed
# and invalid duplicate shadowing) and pre-join synced_to in ONE O(N) jq pass.
jq -s 'map({(.path): (.synced_to // [])}) | add // {}' "$CORPUS_NDJSON" > "$SYNCED_MAP_FILE"
SEL_JSON_TMP="$BENCH_WORK_TMP/selected-paths.json"
jq -R . < "$SELECTED_PATHS_FILE" | jq -s . > "$SEL_JSON_TMP"
jq -sc --slurpfile sel "$SEL_JSON_TMP" --slurpfile sm "$SYNCED_MAP_FILE" '
  ($sel[0] // [] | map({(.): true}) | add // {}) as $allow
  | ($sm[0] // {}) as $smap
  | map(select(
      $allow[.path] == true
      and (.identity | type == "string" and length > 0)
      and (.light | type == "string" and length > 0)
      and (.heavy | type == "string" and length > 0)
    ))
  | unique_by(.path)
  | map(. + { synced_to: ($smap[.path] // []) })
  | .[]
' < "$PARAPHRASES_NDJSON" > "$SELECTED_PARAPHRASES"

echo "Phase 3: lexical lookup (6 × $SAMPLED_QUERY_COUNT = $((6*SAMPLED_QUERY_COUNT)) lookups)"
i=0
: > "$RANKS_NDJSON"
while IFS= read -r line; do
  i=$((i+1))
  rel="$(printf '%s' "$line" | jq -r '.path')"
  identity="$(printf '%s' "$line" | jq -r '.identity // ""')"
  light="$(printf '%s' "$line" | jq -r '.light // ""')"
  heavy="$(printf '%s' "$line" | jq -r '.heavy // ""')"
  st_json="$(printf '%s' "$line" | jq -c '.synced_to // []')"
  for intensity_pair in "identity:$identity" "light:$light" "heavy:$heavy"; do
    intensity="${intensity_pair%%:*}"
    query="${intensity_pair#*:}"
    if [[ "$query" == "(API_ERROR)" ]]; then query=""; fi
    prime_query "$query"
    rk_kb="$(kbsearch_rank "$query" "$rel" "$st_json")"
    rk_grep="$(grep_rank "$query" "$rel" "$st_json")"
    [[ "$rk_kb" =~ ^[0-9]+$ ]] && rk_kb_arg="$rk_kb" || rk_kb_arg="null"
    [[ "$rk_grep" =~ ^[0-9]+$ ]] && rk_grep_arg="$rk_grep" || rk_grep_arg="null"
    jq -nc --arg path "$rel" --arg intensity "$intensity" --argjson kb "$rk_kb_arg" --argjson grep "$rk_grep_arg" \
      '{path:$path,intensity:$intensity} + ({retriever:"kbsearch",rank:$kb}, {retriever:"grep",rank:$grep})' >> "$RANKS_NDJSON"
  done
  if (( i % 50 == 0 )); then
    echo "  lookup progress: $i/$SAMPLED_QUERY_COUNT"
  fi
done < "$SELECTED_PARAPHRASES"

HYBRID_DEGRADED_COUNT=0
if (( HYBRID == 1 )); then
  echo "Phase 3b: hybrid batch-bench lookup (3 × $SAMPLED_QUERY_COUNT = $((3*SAMPLED_QUERY_COUNT)) queries)"
  run_hybrid_batch_ranks "$SELECTED_PARAPHRASES" "$SYNCED_MAP_FILE" "$RANKS_NDJSON" "$SAMPLED_QUERY_COUNT"
fi

# ─── Phase 4: aggregate metrics ────────────────────────────────────────────
echo "Phase 4: aggregating metrics"
agg() {
  local intensity="$1" retriever="$2" k="$3"
  jq -s --arg i "$intensity" --arg r "$retriever" --argjson k "$k" '
    map(select(.intensity == $i and .retriever == $r)) as $rows
    | ($rows | length) as $n
    | if $n == 0 then 0
      else ($rows | map(if (.rank // 99999) <= $k then 1 else 0 end) | add) / $n
      end
  ' < "$RANKS_NDJSON"
}
agg_mrr() {
  local intensity="$1" retriever="$2"
  jq -s --arg i "$intensity" --arg r "$retriever" '
    map(select(.intensity == $i and .retriever == $r)) as $rows
    | ($rows | length) as $n
    | if $n == 0 then 0
      else ($rows | map(if .rank == null then 0 else (1 / .rank) end) | add) / $n
      end
  ' < "$RANKS_NDJSON"
}

R5_ID_KB=$(agg identity kbsearch 5);   R5_LT_KB=$(agg light kbsearch 5);   R5_HV_KB=$(agg heavy kbsearch 5)
R5_ID_GR=$(agg identity grep 5);       R5_LT_GR=$(agg light grep 5);       R5_HV_GR=$(agg heavy grep 5)
R10_ID_KB=$(agg identity kbsearch 10); R10_LT_KB=$(agg light kbsearch 10); R10_HV_KB=$(agg heavy kbsearch 10)
R10_ID_GR=$(agg identity grep 10);     R10_LT_GR=$(agg light grep 10);     R10_HV_GR=$(agg heavy grep 10)
MRR_ID_KB=$(agg_mrr identity kbsearch); MRR_LT_KB=$(agg_mrr light kbsearch); MRR_HV_KB=$(agg_mrr heavy kbsearch)
MRR_ID_GR=$(agg_mrr identity grep);     MRR_LT_GR=$(agg_mrr light grep);     MRR_HV_GR=$(agg_mrr heavy grep)

R5_ID_HYB=0; R5_LT_HYB=0; R5_HV_HYB=0
R10_ID_HYB=0; R10_LT_HYB=0; R10_HV_HYB=0
MRR_ID_HYB=0; MRR_LT_HYB=0; MRR_HV_HYB=0
STAGE3_GATE_JSON="null"
if (( HYBRID == 1 )); then
  R5_ID_HYB=$(agg identity hybrid 5);    R5_LT_HYB=$(agg light hybrid 5);    R5_HV_HYB=$(agg heavy hybrid 5)
  R10_ID_HYB=$(agg identity hybrid 10);  R10_LT_HYB=$(agg light hybrid 10);  R10_HV_HYB=$(agg heavy hybrid 10)
  MRR_ID_HYB=$(agg_mrr identity hybrid); MRR_LT_HYB=$(agg_mrr light hybrid); MRR_HV_HYB=$(agg_mrr heavy hybrid)
  STAGE3_GATE_JSON="$(compute_stage3_gate_json "$R5_ID_KB" "$R5_LT_KB" "$R5_HV_GR" "$R5_ID_HYB" "$R5_LT_HYB" "$R5_HV_HYB" "$SAMPLED_QUERY_COUNT" "$HYBRID_DEGRADED_COUNT")"
fi

GAP_HONESTY=$(awk -v a="$R5_ID_KB" -v b="$R5_HV_KB" 'BEGIN { printf "%.4f", a - b }')
GAP_SKILL_ROI=$(awk -v a="$R5_HV_KB" -v b="$R5_HV_GR" 'BEGIN { printf "%.4f", a - b }')
BUCKET="$(determine_bucket "$R5_HV_KB")"

# 4-decimal rounded versions for human display. The unrounded jq-emitted
# values stay in the sibling JSON for downstream tooling; only the markdown
# learning shows the readable form.
round4() { awk -v v="$1" 'BEGIN { printf "%.4f", v }'; }
R5_ID_KB_R="$(round4 "$R5_ID_KB")"; R5_LT_KB_R="$(round4 "$R5_LT_KB")"; R5_HV_KB_R="$(round4 "$R5_HV_KB")"
R5_ID_GR_R="$(round4 "$R5_ID_GR")"; R5_LT_GR_R="$(round4 "$R5_LT_GR")"; R5_HV_GR_R="$(round4 "$R5_HV_GR")"
R10_ID_KB_R="$(round4 "$R10_ID_KB")"; R10_LT_KB_R="$(round4 "$R10_LT_KB")"; R10_HV_KB_R="$(round4 "$R10_HV_KB")"
R10_ID_GR_R="$(round4 "$R10_ID_GR")"; R10_LT_GR_R="$(round4 "$R10_LT_GR")"; R10_HV_GR_R="$(round4 "$R10_HV_GR")"
MRR_ID_KB_R="$(round4 "$MRR_ID_KB")"; MRR_LT_KB_R="$(round4 "$MRR_LT_KB")"; MRR_HV_KB_R="$(round4 "$MRR_HV_KB")"
MRR_ID_GR_R="$(round4 "$MRR_ID_GR")"; MRR_LT_GR_R="$(round4 "$MRR_LT_GR")"; MRR_HV_GR_R="$(round4 "$MRR_HV_GR")"

# Skill-ROI interpretation depends on sign — kb-search outperforming grep
# (positive) is the "skill earns its keep" finding; underperforming grep
# (negative) is the "two-tier strategy hurts at scale" finding.
if awk -v g="$GAP_SKILL_ROI" 'BEGIN { exit !(g+0 > 0) }'; then
  GAP_SKILL_ROI_NOTE="positive — kb-search outperforms bare grep at heavy paraphrase."
else
  GAP_SKILL_ROI_NOTE="**negative** — bare grep outperforms kb-search at heavy paraphrase. The two-tier strategy's INDEX.md tier-1 hits displace corpus content hits from the cap-20, hurting recall on hard queries."
fi

WORST_N_WITH_CAUSE="[]"
# Cause classification (resolution order, first match wins):
#   missing-frontmatter → no YAML frontmatter; description fallback chain
#     starts at ## Problem / # Title / first-500
#   content-shape       → has frontmatter but no ## Problem section
#   retriever-miss      → has both, AND bare grep found it (kb-search-strategy
#     fails on a well-shaped learning; bench is exposing the two-tier strategy
#     not the learning's content)
#   unknown             → has both AND bare grep also missed (paraphrase
#     drifted too far from any shared tokens — methodology limit, not
#     learning-shape problem)
# See pattern P2 in code-quality + data-integrity review of PR #4045 — the
# previous build collapsed every fm+ps row to "unknown" which read as
# "diagnostic failure" instead of "kb-search-strategy lost to grep on these
# queries", masking the bench's most actionable signal.
WORST_N_WITH_CAUSE=$(jq -s \
  --slurpfile corpus <(jq -s . "$CORPUS_NDJSON") '
  . as $all_ranks
  | ($corpus[0] | map({(.path): {fm: .has_frontmatter, ps: .has_problem_section}}) | add) as $idx
  | ($all_ranks | map(select(.intensity == "heavy" and .retriever == "grep"))
                 | map({(.path): .rank}) | add) as $grep_idx
  | ($all_ranks | map(select(.intensity == "heavy" and .retriever == "kbsearch" and .rank == null)))
  # LOAD-BEARING BOUND (#6736): this truncation to 20 rows is the only thing keeping
  # $WORST_N_WITH_CAUSE off the argv ceiling. The result is bound as
  # `--argjson worst_n "$WORST_N_WITH_CAUSE"` on the report jq near the end of this
  # file — ONE argv argument, and the kernel caps a SINGLE argv argument at
  # MAX_ARG_STRLEN = 131,072 B (bisected on this host: 131,071 B passes, 131,072 B
  # fails E2BIG). NOT `getconf ARG_MAX` (2,097,152 B here); 6% of ARG_MAX still dies.
  #
  # 20 rows measure 4,156 B — 3% of MAX_ARG_STRLEN, which is why this site is NOT
  # converted to --rawfile (churn). The input to this filter is the FULL corpus of
  # kbsearch misses, drawn from ~1,986 learnings; without this cap a bad-retrieval run
  # can put thousands of rows on argv and kill the report with `Argument list too long`
  # AFTER the entire (paid, API-calling) bench has already run. Widening the window is
  # fine up to ~500 rows; removing the cap, or making N corpus-derived, requires
  # spooling to a file and binding `--rawfile … | fromjson` (see domain-model-drift.sh).
  | .[0:20]
  | map(
      .path as $p
      | {
          path: $p,
          rank_heavy_kbsearch: null,
          rank_heavy_grep: ($grep_idx[$p] // null),
          cause: (
            if ($idx[$p].fm // "no") != "yes" then "missing-frontmatter"
            elif ($idx[$p].ps // "no") != "yes" then "content-shape"
            elif ($grep_idx[$p] // null) != null then "retriever-miss"
            else "unknown"
            end
          )
        }
    )
' < "$RANKS_NDJSON")

# Fixture-seed rows (7 hardcoded)
FIXTURE_ROWS="[]"
for seed in "${FIXTURE_SEEDS[@]}"; do
  rk_kb=$(jq -s --arg p "$seed" 'map(select(.path == $p and .intensity == "heavy" and .retriever == "kbsearch"))[0].rank // null' < "$RANKS_NDJSON")
  rk_gr=$(jq -s --arg p "$seed" 'map(select(.path == $p and .intensity == "heavy" and .retriever == "grep"))[0].rank // null' < "$RANKS_NDJSON")
  if (( HYBRID == 1 )); then
    rk_hyb=$(jq -s --arg p "$seed" 'map(select(.path == $p and .intensity == "heavy" and .retriever == "hybrid"))[0].rank // null' < "$RANKS_NDJSON")
    FIXTURE_ROWS=$(jq -nc --argjson cur "$FIXTURE_ROWS" --arg p "$seed" --argjson kb "$rk_kb" --argjson gr "$rk_gr" --argjson hyb "$rk_hyb" \
      '$cur + [{path:$p, rank_heavy_kbsearch:$kb, rank_heavy_grep:$gr, rank_heavy_hybrid:$hyb}]')
  else
    FIXTURE_ROWS=$(jq -nc --argjson cur "$FIXTURE_ROWS" --arg p "$seed" --argjson kb "$rk_kb" --argjson gr "$rk_gr" \
      '$cur + [{path:$p, rank_heavy_kbsearch:$kb, rank_heavy_grep:$gr}]')
  fi
done

# ─── Phase 5: write outputs ────────────────────────────────────────────────
TODAY="$(date +%Y-%m-%d)"
GENERATED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
assert_fixture_dir "$OUTPUT_DIR"
mkdir -p "$OUTPUT_DIR"
LEARNING_PATH="knowledge-base/project/learnings/${TODAY}-retrieval-diagnostic-findings.md"
JSON_OUT_FILE="$OUTPUT_DIR/learning-retrieval-metrics-${TODAY}.json"

echo "Phase 5: writing outputs"

HYBRID_MODEL_EFFECTIVE="${HYBRID_MODEL:-Xenova/all-MiniLM-L6-v2}"
HYBRID_RRF_K_EFFECTIVE="${HYBRID_RRF_K:-60}"
HYBRID_W_LEX_EFFECTIVE="${HYBRID_W_LEX:-1.0}"
HYBRID_W_VEC_EFFECTIVE="${HYBRID_W_VEC:-1.0}"

JSON_TMP="$BENCH_WORK_TMP/metrics-out.json"
jq -n \
  --arg generated_at "$GENERATED_AT" \
  --argjson corpus_count "$TOTAL_COUNT" \
  --argjson sampled_query_count "$SAMPLED_QUERY_COUNT" \
  --arg sample_seed "$SAMPLE_SEED" \
  --arg model_id "$MODEL_ID" \
  --arg hybrid_model_id "$HYBRID_MODEL_EFFECTIVE" \
  --argjson hybrid_rrf_k "$HYBRID_RRF_K_EFFECTIVE" \
  --argjson hybrid_w_lex "$HYBRID_W_LEX_EFFECTIVE" \
  --argjson hybrid_w_vec "$HYBRID_W_VEC_EFFECTIVE" \
  --arg prompt_light "$PROMPT_LIGHT" \
  --arg prompt_heavy "$PROMPT_HEAVY" \
  --argjson has_fm_pct "$HAS_FM_PCT" \
  --argjson has_ps_pct "$HAS_PS_PCT" \
  --argjson fb_desc "$FALLBACK_DESC" \
  --argjson fb_prob "$FALLBACK_PROB" \
  --argjson fb_title "$FALLBACK_TITLE" \
  --argjson fb_500  "$FALLBACK_500" \
  --argjson api_calls "$API_CALLS" \
  --argjson api_retries "$API_RETRIES" \
  --argjson api_errors "$API_ERRORS" \
  --arg cost_estimate "$COST" \
  --argjson hybrid_enabled "$HYBRID" \
  --argjson r5_ikb "$R5_ID_KB" --argjson r5_lkb "$R5_LT_KB" --argjson r5_hkb "$R5_HV_KB" \
  --argjson r5_igr "$R5_ID_GR" --argjson r5_lgr "$R5_LT_GR" --argjson r5_hgr "$R5_HV_GR" \
  --argjson r5_ihyb "$R5_ID_HYB" --argjson r5_lhyb "$R5_LT_HYB" --argjson r5_hhyb "$R5_HV_HYB" \
  --argjson r10_ikb "$R10_ID_KB" --argjson r10_lkb "$R10_LT_KB" --argjson r10_hkb "$R10_HV_KB" \
  --argjson r10_igr "$R10_ID_GR" --argjson r10_lgr "$R10_LT_GR" --argjson r10_hgr "$R10_HV_GR" \
  --argjson r10_ihyb "$R10_ID_HYB" --argjson r10_lhyb "$R10_LT_HYB" --argjson r10_hhyb "$R10_HV_HYB" \
  --argjson mrr_ikb "$MRR_ID_KB" --argjson mrr_lkb "$MRR_LT_KB" --argjson mrr_hkb "$MRR_HV_KB" \
  --argjson mrr_igr "$MRR_ID_GR" --argjson mrr_lgr "$MRR_LT_GR" --argjson mrr_hgr "$MRR_HV_GR" \
  --argjson mrr_ihyb "$MRR_ID_HYB" --argjson mrr_lhyb "$MRR_LT_HYB" --argjson mrr_hhyb "$MRR_HV_HYB" \
  --arg gap_h "$GAP_HONESTY" --arg gap_s "$GAP_SKILL_ROI" \
  --argjson stage3_gate "$STAGE3_GATE_JSON" \
  --argjson fixture_seeds "$FIXTURE_ROWS" \
  --argjson worst_n "$WORST_N_WITH_CAUSE" \
  --arg bucket "$BUCKET" \
  '{
    schema: 3,
    generated_at: $generated_at,
    corpus_count: $corpus_count,
    sampled_query_count: $sampled_query_count,
    sample_seed: $sample_seed,
    model_id: $model_id,
    prompts: { light: $prompt_light, heavy: $prompt_heavy },
    extraction_stats: {
      has_frontmatter_pct: $has_fm_pct,
      has_problem_section_pct: $has_ps_pct,
      fallback_distribution: { description: $fb_desc, problem_section: $fb_prob, title_paragraph: $fb_title, first_500: $fb_500 }
    },
    api_stats: { calls_made: $api_calls, retries: $api_retries, errors: $api_errors },
    cost_estimate_usd: ($cost_estimate | tonumber),
    r5: (
      {
        identity_kbsearch: $r5_ikb, light_kbsearch: $r5_lkb, heavy_kbsearch: $r5_hkb,
        identity_grep:     $r5_igr, light_grep:     $r5_lgr, heavy_grep:     $r5_hgr
      } + (if $hybrid_enabled == 1 then { identity_hybrid: $r5_ihyb, light_hybrid: $r5_lhyb, heavy_hybrid: $r5_hhyb } else {} end)
    ),
    r10: (
      {
        identity_kbsearch: $r10_ikb, light_kbsearch: $r10_lkb, heavy_kbsearch: $r10_hkb,
        identity_grep:     $r10_igr, light_grep:     $r10_lgr, heavy_grep:     $r10_hgr
      } + (if $hybrid_enabled == 1 then { identity_hybrid: $r10_ihyb, light_hybrid: $r10_lhyb, heavy_hybrid: $r10_hhyb } else {} end)
    ),
    mrr: (
      {
        identity_kbsearch: $mrr_ikb, light_kbsearch: $mrr_lkb, heavy_kbsearch: $mrr_hkb,
        identity_grep:     $mrr_igr, light_grep:     $mrr_lgr, heavy_grep:     $mrr_hgr
      } + (if $hybrid_enabled == 1 then { identity_hybrid: $mrr_ihyb, light_hybrid: $mrr_lhyb, heavy_hybrid: $mrr_hhyb } else {} end)
    ),
    gap_honesty:    ($gap_h | tonumber),
    gap_skill_roi:  ($gap_s | tonumber),
    fixture_seeds:  $fixture_seeds,
    worst_n:        $worst_n,
    bucket:         $bucket,
    r5_identity:    $r5_ikb,
    r5_light:       $r5_lkb,
    r5_heavy:       $r5_hkb
  } + (if $hybrid_enabled == 1 then {
    hybrid_config: {
      model_id: $hybrid_model_id,
      rrf_k: $hybrid_rrf_k,
      w_lex: $hybrid_w_lex,
      w_vec: $hybrid_w_vec,
      max_embedded_chunks_per_doc: 6
    },
    gap_hybrid_vs_grep: $stage3_gate.gap_hybrid_vs_grep,
    stage3_gate: $stage3_gate
  } else {} end)' > "$JSON_TMP"
mv "$JSON_TMP" "$JSON_OUT_FILE"
echo "  wrote $JSON_OUT_FILE"

enforce_stage3_gate() {
  if (( HYBRID == 1 )); then
    echo "stage3_gate: $STAGE3_GATE_JSON"
    if ! jq -e '.stage3_gate.passed == true' "$JSON_OUT_FILE" >/dev/null 2>&1; then
      echo "error: Stage 3 retrieval gate FAILED (see $JSON_OUT_FILE)" >&2
      exit 1
    fi
  fi
}

if (( METRICS_ONLY == 1 )); then
  enforce_stage3_gate
  exit 0
fi

CLOSE_LINE="$(build_close_comment_line "$BUCKET" "$R5_HV_KB_R" "$LEARNING_PATH")"

# Render learning markdown.
LEARNING_TMP="$BENCH_WORK_TMP/learning-out.md"
{
  cat <<EOF
---
title: Retrieval Diagnostic Findings (#4043)
date: $TODAY
category: workflow-patterns
tags: [retrieval, kb-search, compound, benchmark, diagnostic]
problem_type: workflow_diagnostic
issue: 4043
pr: 4045
description: One-shot bench of kb-search + bare-grep retrieval against the learnings corpus at three paraphrase intensities; pre-committed bucket-driven closure of #4043.
---

# Retrieval Diagnostic Findings (#4043)

## TL;DR

Bucket: **\`$BUCKET\`**. \`R@5(heavy, kb-search) = $R5_HV_KB_R\` across $TOTAL_COUNT learnings.

EOF
  case "$BUCKET" in
    vindicate)        echo "**Recommended action:** \`Closes #4043\`. No follow-up. The 2026-04-07 file-based-retrieval framing is vindicated by evidence." ;;
    surface-rewrites) echo "**Recommended action:** \`Closes #4043\`. File ONE follow-up issue with the worst-N list below as acceptance-criteria checklist." ;;
    reopen-rag)       echo "**Recommended action:** \`Closes #4043\`. File ONE follow-up issue to reopen the 2026-04-07 RAG/embeddings decision." ;;
  esac
  cat <<EOF

## Methodology

Per the plan (\`knowledge-base/project/plans/2026-05-19-feat-learnings-retrieval-bench-plan.md\`) and post-first-run revision (see commit \`3fb52a05\`):

- **Three paraphrase intensities** generated per learning: \`identity\` (ground-truth verbatim, no LLM), \`light\` (synonym substitution via Haiku), \`heavy\` (different framing via Haiku).
- **Keyword extraction from each query.** The retriever does NOT pass the full paraphrase sentence to \`grep -F\` (the original plan did; that yielded vacuous 0 because sentence-paraphrases never substring-match verbatim source text). Instead, a bash heuristic extracts the top-3 longest non-stopword tokens (≥4 chars, drop all-numeric, dedup) from each query.
- **Token-overlap ranking.** Each candidate path is scored by the number of distinct extracted tokens that substring-match it (case-insensitive). Sort by score desc, ties broken by lexicographic path order, cap top-20.
- **Two retrievers** exercised per intensity: a bash emulator of kb-search's two-tier strategy (INDEX.md title-line token-overlap as tier-1 → KB-wide content token-overlap as tier-2, combined unique cap-20), and a learnings-only baseline (single-tier token-overlap against \`knowledge-base/project/learnings/\`).
- **min-rank synced_to semantics:** if a learning declares \`synced_to:\`, the source's rank is the BEST (lowest) position across {source_path, synced_to[…]} in the retriever's combined output. This biases R@5 upward vs. the strict "source-only" definition and is documented here so a future reader does NOT conflate the two.
- **kb-search is a strategy, not a skill call.** The bench replicates the two-tier strategy in bash because (a) the skill is a Markdown prompt agents interpret, not a CLI, and (b) the strategy is the stable interface — its grep flags survive Markdown wording changes.
- **Headline numbers are a proxy, not a direct measurement.** Token-overlap retrieval is an upper-bound proxy of true \`kb-search\` skill recall. The skill itself takes a single \`\$KEYWORD\` argument; the bench's top-3-token-overlap shape is more permissive than a single-keyword call would be. Read R@5 as "the skill's recall ceiling under a charitable keyword-extraction assumption", not as "the skill's recall when used in practice."

## Results

### Corpus-wide R@5 / R@10 / MRR (6 cells each)

|                      | kb-search    | bare grep    |
|---                   |---           |---           |
| **R@5 identity**     | $R5_ID_KB_R  | $R5_ID_GR_R  |
| **R@5 light**        | $R5_LT_KB_R  | $R5_LT_GR_R  |
| **R@5 heavy**        | $R5_HV_KB_R  | $R5_HV_GR_R  |
| **R@10 identity**    | $R10_ID_KB_R | $R10_ID_GR_R |
| **R@10 light**       | $R10_LT_KB_R | $R10_LT_GR_R |
| **R@10 heavy**       | $R10_HV_KB_R | $R10_HV_GR_R |
| **MRR identity**     | $MRR_ID_KB_R | $MRR_ID_GR_R |
| **MRR light**        | $MRR_LT_KB_R | $MRR_LT_GR_R |
| **MRR heavy**        | $MRR_HV_KB_R | $MRR_HV_GR_R |

### Gap signals

- **Honesty gap (R@5 identity − heavy, kb-search):** $GAP_HONESTY — if < 0.05 the heavy paraphrase is too close to identity and prompts need tightening before treating corpus numbers as load-bearing.
- **Skill-ROI gap (R@5 heavy: kb-search − grep):** $GAP_SKILL_ROI — $GAP_SKILL_ROI_NOTE

### Fixture-seed sub-corpus (7 seeds, heavy-paraphrase pass)

EOF
  jq -r '.[] | "- `\(.path)` — kb-search rank: \(.rank_heavy_kbsearch // "null"), grep rank: \(.rank_heavy_grep // "null")"' <<< "$FIXTURE_ROWS"

  cat <<EOF

If all 7 are findable (rank ≤ 5) the methodology may be too easy; if all 7 are unfindable the diagnostic is detecting the right shapes.

## Worst-N Unfindable

EOF
  if [[ "$(echo "$WORST_N_WITH_CAUSE" | jq 'length')" -eq 0 ]]; then
    echo "_None — every learning is findable at heavy paraphrase via kb-search._"
  else
    jq -r '.[] | "- `\(.path)` — cause: **\(.cause)**"' <<< "$WORST_N_WITH_CAUSE"
  fi

  cat <<EOF

## Recommended Action

**Bucket:** \`$BUCKET\`.

Run this verbatim before marking PR #4045 ready:

\`\`\`bash
$CLOSE_LINE
\`\`\`

Per plan, atomic closure via \`Closes #4043\` in PR body lands the close on merge.

## Bench Revision History

The first \`--confirm\` run on 2026-05-19 produced bucket=\`reopen-rag\` with R@5(light|heavy, *) ≡ 0 — degenerate. Three independent bugs were discovered and fixed before the rerun whose numbers appear above:

1. **jq null-rank drop** (code). The per-row writer used \`--arg rank "" | select(length>0)|tonumber? // null\` which silently emitted NO output when rank was empty — null-rank rows never landed in \`ranks.ndjson\`. Fixed by switching to \`--argjson rank null\` (or numeric).
2. **Sentence-as-grep-query** (methodology). The plan §Phase 3 passed the full paraphrase sentence to \`grep -F\`. Real kb-search consumes a short \$KEYWORD; a 1-2 sentence paraphrase never substring-matches verbatim source text. Fixed by adding bash-side keyword extraction (top-3 longest non-stopword tokens, ≥4 chars, drop all-numeric, dedup) + token-overlap ranking.
3. **Git pathspec coverage** (code). The pathspec \`'knowledge-base/project/learnings/**/*.md'\` matched ONLY files in subdirs (gobwas \`**\` requires intermediate dirs — same trap as \`2026-03-21-lefthook-gobwas-glob-double-star.md\`). The first run searched 301/1117 files (27% of corpus). Fixed by switching to directory-prefix pathspec + \`:(exclude,glob)**/archive/**\` long-form exclude.

All three fixes shipped together in commit \`3fb52a05\` with 13 new self-tests. The 7/7-fixture-seed-null methodology-suspect signal that fired on the first run no longer fires (3/7 seeds found at heavy_kbsearch, ranks 1, 7, 16).
EOF
} > "$LEARNING_TMP"
mv "$LEARNING_TMP" "$REPO_ROOT/$LEARNING_PATH"
echo "  wrote $LEARNING_PATH"

echo
echo "================================================================"
echo "BUCKET: $BUCKET"
echo "R5_HEAVY_KBSEARCH: $R5_HV_KB_R"
echo "CLOSE_CMD: $CLOSE_LINE"
echo "================================================================"
echo
echo "Run the CLOSE_CMD verbatim before marking PR ready."
enforce_stage3_gate
