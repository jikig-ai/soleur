#!/usr/bin/env bash
# Runtime contract has moved to apps/web-platform/server/inngest/functions/cron-compound-promote.ts
# (TR9 PR-11). This script remains on disk for operator-local hand-testing only.
#
# Driver for the compound-promotion-loop weekly cron (Issue: #2720).
#
# Pipeline (5 stages, fail-soft):
#   1. Opt-in gate — exit no-op unless promotion-config.yml has enabled:true.
#   2. Per-week cap — derived from open `self-healing/auto` PRs (no state file).
#   3. GDPR shell pre-pass — drop any learning whose body matches the canonical
#      PII regex BEFORE the Anthropic call. Load-bearing safety: a leaked PII
#      learning becomes a public PR body.
#   4. Retired-rule pre-pass — drop any learning whose path appears in a
#      breadcrumb in scripts/retired-rule-ids.txt (no re-promotion of demoted
#      rules).
#   5. Anthropic API call — cluster the surviving corpus via plain `curl`.
#      No claude-code-action wrapper (token-revocation post-step would break
#      subsequent gh calls in the same job — see ADR-021).
#
# Output sentinels (stdout, one per line):
#   ::compound-promote-status::<no-config|disabled|enabled|week-cap-reached|empty-corpus>
#   ::compound-promote-week-cap::<remaining-int>
#   ::compound-promote-pii-excluded::<path>
#   ::compound-promote-retired-excluded::<path>
#   ::compound-promote-clusters-json::<base64-no-newline>
#
# Test toggles:
#   COMPOUND_PROMOTE_FIXTURE_ROOT — override repo root (default: git toplevel).
#   GH_BIN  — mock `gh`  binary path.
#   CURL_BIN — mock `curl` binary path.
#
# Sister scripts: scripts/rule-prune.sh (demotion); scripts/rule-metrics-aggregate.sh.
# Plan: knowledge-base/project/plans/archive/20260511-172959-2026-05-11-feat-compound-promotion-loop-plan.md.
set -euo pipefail

# (#7797) Refuse to run under shell tracing while a live credential is set: `set -x`
# would trace the token into whatever collects this script's output. `case "$-" in *x*)`
# tests whether tracing is ON rather than enumerating the eight ways to turn it on, two
# of which carry no `-x` token at all.
case "$-" in
  *x*)
    if [ -n "${ANTHROPIC_API_KEY:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

REPO_ROOT="${COMPOUND_PROMOTE_FIXTURE_ROOT:-$(git rev-parse --show-toplevel)}"
# #6794: frontmatter-strip contract (defines strip_frontmatter). Sourced so the
# always-loaded byte measurement below runs on the same stripped basis as the
# commit gate. strip.sh is a CODE dependency colocated in this script's own tree,
# so resolve it from the script dir — NOT $REPO_ROOT, which the test harness
# repoints to a minimal fixture tree via COMPOUND_PROMOTE_FIXTURE_ROOT. Sourcing
# (not executing) only defines the function.
_CP_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$_CP_SCRIPT_DIR/lib/frontmatter-strip/strip.sh"
CONFIG="$REPO_ROOT/knowledge-base/project/promotion-config.yml"
LEARNINGS_DIR="$REPO_ROOT/knowledge-base/project/learnings"
RETIRED_FILE="$REPO_ROOT/scripts/retired-rule-ids.txt"
WEEK_CAP_DEFAULT=2
GH_BIN="${GH_BIN:-gh}"
CURL_BIN="${CURL_BIN:-curl}"

# The key reaches curl on a stdin config (`header = "x-api-key: <key>"`), a quoted
# line-oriented grammar: a quote or newline inside the key would end the header value and
# let the rest be read as further directives (a second `url =`, a `proxy =`). So the key
# must match the token class `[A-Za-z0-9._~+/=-]` or the script refuses, value-free
# (the marker names the script and a reason, never the key), with exit 1 -- this script's
# one failure class, which turns its workflow step red -- instead of surfacing later as an
# empty-content error after a 401. `LC_ALL=C` pins both the range and `[[:cntrl:]]`.
# An unset or empty key keeps its own refusal at the call site below.
_cp_refuse_malformed_api_key() {
  local LC_ALL=C reason=""
  case "${ANTHROPIC_API_KEY:-}" in
    '') return 0 ;;
    *[[:cntrl:]]*) reason=control_char ;;
    *[!A-Za-z0-9._~+/=-]*) reason=token_shape ;;
  esac
  [[ -z "$reason" ]] && return 0
  printf 'SOLEUR_CREDENTIAL_REFUSED script=compound-promote reason=%s\n' "$reason" >&2
  printf '::error::ANTHROPIC_API_KEY has characters outside [A-Za-z0-9._~+/=-]; refusing before any API call\n' >&2
  exit 1
}

# 1. Opt-in gate ---------------------------------------------------------------
if [[ ! -f "$CONFIG" ]]; then
  printf '::compound-promote-status::no-config\n'
  exit 0
fi
# awk extraction tolerates trailing inline comments and surrounding whitespace.
# `^enabled[ \t]*:` matches both `enabled: x` and `enabled : x` (space before
# colon is legal YAML and the previous regex missed it). Avoids the yq dep.
ENABLED=$(awk '/^[ \t]*enabled[ \t]*:/ { sub(/^[^:]*:[ \t]*/, "", $0); sub(/[ \t]*#.*/, "", $0); gsub(/[ "'\''\t]/, "", $0); print $0; exit }' "$CONFIG")
if [[ "$ENABLED" != "true" ]]; then
  printf '::compound-promote-status::disabled\n'
  exit 0
fi
printf '::compound-promote-status::enabled\n'

# 2. Per-week cap (derived from open self-healing/auto PRs) --------------------
OPEN_COUNT=$("$GH_BIN" pr list --label self-healing/auto --state open --json number --jq length 2>/dev/null || echo 0)
[[ -z "$OPEN_COUNT" ]] && OPEN_COUNT=0
REMAINING=$(( WEEK_CAP_DEFAULT - OPEN_COUNT ))
if (( REMAINING <= 0 )); then
  printf '::compound-promote-week-cap::0\n'
  printf '::compound-promote-status::week-cap-reached\n'
  exit 0
fi
printf '::compound-promote-week-cap::%d\n' "$REMAINING"

# 3. GDPR shell pre-pass -------------------------------------------------------
# Heuristic PII / credential regex (fails OPEN — any match excludes the file):
#   - email | IPv4 | IBAN (canonical PII shapes)
#   - JWT / Anthropic / GitHub / AWS / Stripe / Slack token shapes
# Known posture: the canonical credential class [A-Za-z0-9._~+/=-] makes the
# gate slightly over-excluding — a `ghp_/sbp_/…` prefix-enumeration slug or a
# `ghs_feature-name` identifier in prose scores as a match and drops the file
# (observable via ::compound-promote-pii-excluded::). Fail-closed toward the
# DPA-covered model call is the intended direction; do not narrow to prose-
# shaped tokens without a documented rationale.
# Cheap, deterministic. Human reviewer at PR time + Anthropic processor DPA
# are the second and third lines of defense. The runbook acknowledges that
# novel shapes (phone numbers, customer slugs, prod IDs without prefix) still
# slip through.
PII_REGEX='([a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,})|([0-9]{1,3}(\.[0-9]{1,3}){3})|([A-Z]{2}[0-9]{2}[A-Z0-9]{4}[0-9]{7}([A-Z0-9]?){0,16})|(eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+)|(sk-ant-[A-Za-z0-9_-]{20,})|(gh[pousr]_[A-Za-z0-9._~+/=-]{20,})|(github_pat_[A-Za-z0-9._~+/=-]{20,})|(AKIA[0-9A-Z]{16})|((sk|pk)_(live|test)_[A-Za-z0-9]{20,})|(xox[baprs]-[A-Za-z0-9-]{10,})'
SAFE_FILES=()
if [[ -d "$LEARNINGS_DIR" ]]; then
  while IFS= read -r -d '' file; do
    rel="${file#"$REPO_ROOT/"}"
    if grep -qE "$PII_REGEX" "$file" 2>/dev/null; then
      printf '::compound-promote-pii-excluded::%s\n' "$rel"
      continue
    fi
    SAFE_FILES+=("$file")
  done < <(find "$LEARNINGS_DIR" -type f -name '*.md' ! -path '*/archive/*' -print0 2>/dev/null || true)
fi

# 4. Retired-rule pre-pass ------------------------------------------------------
# Read scripts/retired-rule-ids.txt; for any path-like token in the breadcrumb
# column (col 4, `|`-separated), drop matching learnings from the corpus.
if [[ -f "$RETIRED_FILE" && ${#SAFE_FILES[@]} -gt 0 ]]; then
  declare -A RETIRED_PATHS=()
  while IFS='|' read -r _id _date _pr breadcrumb; do
    [[ -z "${breadcrumb:-}" ]] && continue
    while IFS= read -r token; do
      [[ -z "$token" ]] && continue
      RETIRED_PATHS["$token"]=1
    # Broadened from `knowledge-base/project/learnings/...` to any kb path so
    # the extractor matches both manual retirements (constitution, skills) and
    # rule-prune-generated rows. Strips trailing `|` so the regex doesn't eat
    # the column separator. Path tokens with spaces are not supported (the
    # repo's convention is kebab-case).
    done < <(printf '%s\n' "$breadcrumb" | grep -oE 'knowledge-base/[^ |]+\.md' || true)
  done < "$RETIRED_FILE"

  FILTERED_FILES=()
  for file in "${SAFE_FILES[@]}"; do
    rel="${file#"$REPO_ROOT/"}"
    if [[ -n "${RETIRED_PATHS[$rel]:-}" ]]; then
      printf '::compound-promote-retired-excluded::%s\n' "$rel"
      continue
    fi
    FILTERED_FILES+=("$file")
  done
  SAFE_FILES=("${FILTERED_FILES[@]+"${FILTERED_FILES[@]}"}")
fi

if (( ${#SAFE_FILES[@]} == 0 )); then
  printf '::compound-promote-status::empty-corpus\n'
  exit 0
fi

# 5. Anthropic API call --------------------------------------------------------
# Plain curl — no claude-code-action wrapper (see ADR-021). The API key only
# enters the env block of the workflow's promote step; never logged.
if [[ -z "${ANTHROPIC_API_KEY:-}" ]]; then
  echo "::error::ANTHROPIC_API_KEY not set" >&2
  exit 1
fi
# Shape guard, BEFORE any call and before the corpus work below (see the function).
_cp_refuse_malformed_api_key

# Build corpus JSON: { path, summary } per file. Summary is head -n 10 of the
# file body — bounds prompt size on the ~947-file corpus and avoids piping
# full file contents to Anthropic.
#
# Pattern: emit one NDJSON line per file into a tempfile, then `jq -s` slurps
# the whole tempfile in a single pass. Avoids the O(n²) "re-parse the whole
# array on every iteration" pattern from the first draft (measured 22s on
# 953 files; the slurp variant is ~1.3s — 15x faster and degrades linearly).
CORPUS_NDJSON=$(mktemp)
trap 'rm -f "$CORPUS_NDJSON"' EXIT
for file in "${SAFE_FILES[@]}"; do
  rel="${file#"$REPO_ROOT/"}"
  summary=$(head -n 10 "$file" | jq -Rs .)
  jq -nc --arg path "$rel" --argjson summary "$summary" '{path: $path, summary: $summary}' >> "$CORPUS_NDJSON"
done

# Compute live always-loaded byte size of the AGENTS payload. The LLM cannot
# inspect the repo filesystem, so the driver injects the current size into the
# prompt. The post-apply byte cap is also enforced in the workflow after
# `git apply` lands (defense-in-depth — prompt compliance is best-effort).
AGENTS_INDEX="$REPO_ROOT/AGENTS.md"
AGENTS_CORPUS="$REPO_ROOT/AGENTS.rules.md"
# Measure on the FRONTMATTER-STRIPPED basis (#6794) — strip is a no-op on
# AGENTS.md (no leading `---`), so this matches the linter's authority
# (b_index raw + b_corpus stripped) exactly.
#
# FAIL LOUD on a missing input (ADR-151). The previous `[[ -f … ]] &&` form read
# an absent file as a silent 0 bytes, which would UNDER-report the payload and
# invent phantom headroom for the proposer — a governance instrument that
# under-reports its own input is the #7008 defect class.
for _f in "$AGENTS_INDEX" "$AGENTS_CORPUS"; do
  if [[ ! -f "$_f" ]]; then
    echo "ERROR: $_f missing — refusing to compute the always-loaded payload." >&2
    exit 1
  fi
done
ALWAYS_LOADED_NOW=$(( $(strip_frontmatter < "$AGENTS_INDEX" | wc -c) + $(strip_frontmatter < "$AGENTS_CORPUS" | wc -c) ))
# Always-loaded byte budgets. Source of truth: scripts/lint-agents-rule-budget.py
# (B_ALWAYS_REJECT / B_ALWAYS_WARN); agreement is enforced by
# scripts/lint-agents-compound-sync.sh. Do not edit one side alone — that de-sync
# is what issue #6461 was filed for.
#
# UNIT (unit-exact, #6794): the measurements above strip frontmatter before
# `wc -c`, so they use the SAME basis as the linter's thresholds
# (b_index raw + b_corpus stripped). The previously-documented ~73 B raw-vs-stripped
# skew is closed; the comparison is exact. (This operator-local hand-testing
# script emits advisory prompt text, not a gate, so the runtime's over-strip
# guard lives only in cron-compound-promote.ts, not here.)
#
# Hard ceiling, mirroring the commit gate (post-apply enforcement).
ALWAYS_LOADED_CAP=46000
# Budget the LLM proposes against: the WARN floor, deliberately below the hard
# ceiling so a cluster cannot pin the registry at the cap with zero headroom.
PROPOSE_ALWAYS_LOADED_BUDGET=44000

# Clustering prompt: tier='skill'|'agents-core' (index/body separation, PR #3496).
# - agents-core targets AGENTS.rules.md and is gated on the live always-loaded
#   payload size injected below. The workflow enforces target_path allowlist
#   AND a post-apply byte cap — the LLM is told the numbers but not trusted.
# - cluster_hash is now computed in the workflow from source_learnings, so the
#   LLM no longer needs to compute it (the field is ignored if supplied; the
#   prompt asks for it only as a structural placeholder so older clients keep
#   parsing the schema). Removed the "compute sha256" instruction so the LLM
#   stops generating speculative hex.
PROMPT=$(cat <<EOF
You are a clustering agent. Cluster the following learnings by problem/root-cause similarity. Return up to ${REMAINING} qualifying clusters (each with >=5 source learnings) as a JSON array.
Schema: [{cluster_hash:'', tier:'skill'|'agents-core', target_path:string, source_learnings:[paths], proposed_diff_unified:string, rationale:string, byte_impact:{before:int,after:int,delta:int}}].
Apply AGENTS.md cq-agents-md-tier-gate: already-enforced -> skip; domain-scoped -> skill; cross-cutting -> agents-core targeting AGENTS.rules.md. AGENTS.md (index) + AGENTS.rules.md (the whole rule corpus) are loaded on every session; there are no conditional sidecars (ADR-151).
Current always-loaded payload (AGENTS.md + AGENTS.rules.md) is ${ALWAYS_LOADED_NOW} bytes; propose against a budget of ${PROPOSE_ALWAYS_LOADED_BUDGET} bytes (the warn floor — leave headroom, do not aim for the hard ceiling). For agents-core targets, REFUSE the cluster if ${ALWAYS_LOADED_NOW} + your byte_impact.delta exceeds ${PROPOSE_ALWAYS_LOADED_BUDGET} — emit fewer/smaller clusters instead.
target_path MUST be one of: AGENTS.rules.md, plugins/soleur/skills/<skill-name>/SKILL.md. The workflow refuses any other path. cluster_hash is ignored (the workflow computes it).
Output ONLY the JSON array, nothing else.
EOF
)
printf '::compound-promote-byte-budget::%d:%d\n' "$ALWAYS_LOADED_NOW" "$ALWAYS_LOADED_CAP"

REQUEST=$(jq -n \
  --arg model "claude-sonnet-5-6" \
  --argjson max_tokens 16384 \
  --arg prompt "$PROMPT" \
  --slurpfile corpus "$CORPUS_NDJSON" \
  '{model: $model, max_tokens: $max_tokens, output_config: {effort: "high"}, messages: [{role: "user", content: ($prompt + "\n\nCorpus:\n" + ($corpus | tostring))}]}')

# The API key is delivered on a stdin config (`--config -`), never as an argument: an
# argv header is readable by every local user in /proc/<pid>/cmdline and `ps` for the life
# of the process (argv-bearer sweep S2, D7). It is fed by a PROCESS SUBSTITUTION, not
# `printf | curl`: under pipefail a consumer that never reads stdin can make the producer
# die on SIGPIPE and the pipeline report 141 (when the config outgrows the pipe buffer or the
# consumer closes first; the compound-promote suite pins it with an oversized key). `--disable` is FIRST (it aborts ~/.curlrc
# parsing, so a rc file cannot add a proxy or a header) and `--noproxy '*'` keeps an
# ALL_PROXY/HTTPS_PROXY from redirecting the credentialed request. The body stays
# `-d "$REQUEST"`: it is non-secret corpus text and the suite captures it from `-d`.
# The non-secret headers stay arguments.
RESPONSE=$("$CURL_BIN" --disable --noproxy '*' -sS https://api.anthropic.com/v1/messages \
  -H "anthropic-version: 2023-06-01" \
  -H "content-type: application/json" \
  -d "$REQUEST" \
  --config - < <(printf 'header = "x-api-key: %s"\n' "$ANTHROPIC_API_KEY"))

# A 401 or 529 body has no stop_reason: that is an API error, not an answer.
STOP_REASON=$(echo "$RESPONSE" | jq -r '.stop_reason // empty' 2>/dev/null || echo "")
if [[ -z "$STOP_REASON" ]]; then
  echo "::error::Anthropic API response has no stop_reason" >&2
  echo "$RESPONSE" | head -c 500 >&2
  exit 1
fi

# Only `end_turn` is a finished answer. Any other stop (cut, refused, failed schema, or one
# we do not know yet) is not parsed: emit an empty list rather than a partial one.
if [[ "$STOP_REASON" != "end_turn" ]]; then
  echo "::warning::Anthropic response did not finish (stop_reason: ${STOP_REASON//[^a-z_]/}) — emitting empty clusters" >&2
  printf '::compound-promote-clusters-json::%s\n' "$(printf '%s' '[]' | base64 | tr -d '\n')"
  exit 0
fi

# Extract the assistant's text reply.
CLUSTERS_TEXT=$(echo "$RESPONSE" | jq -r '[.content[]? | select(.type == "text") | .text | strings] | last // empty' 2>/dev/null || echo "")
if [[ -z "$CLUSTERS_TEXT" ]]; then
  echo "::error::Anthropic API returned empty content" >&2
  echo "$RESPONSE" | head -c 500 >&2
  exit 1
fi

# Defensive JSON-shape validation. Fail soft (emit empty array) so the caller
# workflow does not crash on a malformed response.
if ! CLUSTERS_JSON=$(echo "$CLUSTERS_TEXT" | jq -e 'if type == "array" then . else error("not an array") end' 2>/dev/null); then
  echo "::error::Anthropic response is not a valid JSON array" >&2
  echo "$CLUSTERS_TEXT" | head -c 500 >&2
  printf '::compound-promote-clusters-json::%s\n' "$(printf '%s' '[]' | base64 | tr -d '\n')"
  exit 0
fi

# Hard slice at REMAINING — load-bearing defense against the LLM emitting more
# clusters than the per-week cap allows.
CLUSTERS_JSON=$(echo "$CLUSTERS_JSON" | jq --argjson cap "$REMAINING" '.[0:$cap]')

CLUSTERS_B64=$(printf '%s' "$CLUSTERS_JSON" | base64 | tr -d '\n')
printf '::compound-promote-clusters-json::%s\n' "$CLUSTERS_B64"
