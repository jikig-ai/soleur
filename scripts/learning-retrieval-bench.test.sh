#!/usr/bin/env bash
# learning-retrieval-bench.test.sh — nothing ran `learning-retrieval-bench.sh --self-test` in CI, so
# its red state went unnoticed for 18 days (2026-09-20 .. 2026-10-08) and a caller's environment
# could change its result.
#
# PROPERTY. `--self-test` is HERMETIC: its verdict does not depend on the caller's environment and it
# never reaches the network. "The caller's environment" is the set of inputs the script reads:
#   * NO_PARAPHRASE=1 (the production kill switch) must not disable the Stage 2 rows; unreset, the
#     run is 173 passed / 4 failed.
#   * An exported ANTHROPIC_API_KEY must not turn the Stage 2 rows into live API calls; unreset,
#     kbsearch_rank passes its key gate and invokes the real curl with the caller's key.
#   * A caller's CURL_BIN must not be what a row calls.
#   * An inherited GIT_DIR / GIT_INDEX_FILE (a git hook exports them) must not redirect the script's
#     git calls or its fixture repositories: unscrubbed, the run dies with rc=128.
#   * LEARNINGS_ROOT / INDEX_PATH / OUTPUT_DIR / KB_DIR pointing nowhere must not matter.
#   * A TMPDIR holding a quote, a dollar sign or a backtick must not break the generated curl stubs
#     (they interpolate paths into a script body; unquoted, six rows fail).
#
# ASSEMBLY. ONE run of the real script as a subprocess from the repo root, under `env -i` plus an
# allowlist, with every hostile value above set at once. One run is enough: the hostile environment is
# a superset of the clean one. The run is judged on independent things: the exit code, a summary line
# with FAIL=0, a literal assertion-count floor that does not come from the script under test, and named
# rows that the leaks would silence or distort. A recording stub is passed as CURL_BIN: it is a SECOND
# layer only. self_test() overwrites CURL_BIN with its own fail-closed stub, so while that stub exists
# nothing can reach this recorder; the runtime leak guard is the in-script row "hermeticity: no row
# invoked the fail-closed default CURL_BIN", which this suite pins by name. The recorder takes over if
# that default is ever removed, and the suite proves it can count (positive control) so a zero is a
# measurement.
#
# AUTHORING (work/SKILL.md): never `producer | grep -q` under pipefail (grep a file or use [[ == ]]);
# rc is captured on its own line; verdict helpers are defined before any assertion and proven by an
# instrument self-test; scratch is mktemp-based with an owning EXIT trap.

# shellcheck disable=SC2016  # recorder stub body is single-quoted on purpose
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${LEARNING_RETRIEVAL_BENCH_SCRIPT:-$REPO_ROOT/scripts/learning-retrieval-bench.sh}"
export TMPDIR="${TMPDIR:-/var/tmp}"
TESTROOT="$(mktemp -d -t lrb-selftest.XXXXXXXX)" || exit 2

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
assert_fixture_dir "$TESTROOT"
# shellcheck disable=SC2329  # invoked through the EXIT trap
cleanup() { rm -rf -- "$TESTROOT"; }
trap cleanup EXIT INT TERM HUP

# The script resolves its repository from the working directory; a caller's cwd must not matter here.
cd "$REPO_ROOT" || exit 2

# ---- verdict helpers + instrument self-test --------------------------------------------------------
PASS=0; FAIL=0
pass() { PASS=$((PASS + 1)); echo "  [ok] $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  [FAIL] $1" >&2; }
check() { # check <name> <rc-of-condition>
  if [[ "$2" == 0 ]]; then pass "$1"; else fail "$1"; fi
}
# Drive the verdict helpers once each: a helper that no longer moves its counters (or `check` routing a
# failure to pass) would otherwise report green with nothing asserted.
_sp=$PASS; _sf=$FAIL
check "instrument self-test (expected pass)" 0 >/dev/null 2>&1
check "instrument self-test (expected fail)" 1 >/dev/null 2>&1
if (( PASS != _sp + 1 )) || (( FAIL != _sf + 1 )); then
  echo "[FATAL] instrument self-test failed: check() does not route pass/fail to the right counter" >&2; exit 1
fi
PASS=$_sp; FAIL=$_sf

[[ -f "$SCRIPT" ]] || { echo "[FATAL] script under test not found: $SCRIPT" >&2; exit 2; }

# ---- the recording curl stub (second layer; see ASSEMBLY) ------------------------------------------
CALLS="$TESTROOT/curl-calls"
REC="$TESTROOT/curl-recorder"
: > "$CALLS"
printf '%s\n' '#!/usr/bin/env bash' 'printf "%s\n" "call" >> "'"$CALLS"'"' 'exit 7' > "$REC"
chmod +x "$REC"

calls_count() { wc -l < "$CALLS" | tr -d ' '; }

# Positive control: the recorder counts. Without this a zero below could mean "cannot count".
"$REC" --probe >/dev/null 2>&1
check "recorder positive control: one invocation is counted as 1" "$([[ "$(calls_count)" == 1 ]] && echo 0 || echo 1)"
: > "$CALLS"

# ---- the one run: real script, hostile environment -------------------------------------------------
HOME_DIR="$TESTROOT/home"; mkdir -p "$HOME_DIR"
# The benches run thousands of `git grep` calls over 20 tiny files: starting threads costs more than the search.
printf '[grep]\n\tthreads = 1\n' > "$HOME_DIR/.gitconfig"
# A TMPDIR with a space, a double quote, a dollar sign and a backtick: the generated curl stubs must
# survive it. Created as a real directory so mktemp inside the script works.
WEIRD_TMP="$TESTROOT/"'we ird"$x`y'
mkdir -p "$WEIRD_TMP"
# A synthetic key SHAPE (passes the script's own character check, matches no vendor pattern).
SYNTH_KEY="synthetic-selftest-leak-probe-key"
NOWHERE="$TESTROOT/does-not-exist"
OUT="$TESTROOT/selftest.out"
env -i PATH="$PATH" HOME="$HOME_DIR" TMPDIR="$WEIRD_TMP" LC_ALL=C \
  NO_PARAPHRASE=1 ANTHROPIC_API_KEY="$SYNTH_KEY" CURL_BIN="$REC" \
  GIT_DIR="$NOWHERE/git" GIT_INDEX_FILE="$NOWHERE/index" \
  LEARNINGS_ROOT="$NOWHERE/learnings" INDEX_PATH="$NOWHERE/INDEX.md" OUTPUT_DIR="$NOWHERE/out" KB_DIR="$NOWHERE/kb" \
  bash "$SCRIPT" --self-test > "$OUT" 2>&1
RUN_RC=$?

check "self-test exits 0 under every hostile input at once" "$([[ "$RUN_RC" == 0 ]] && echo 0 || echo 1)"

SUMMARY="$(grep -E '^== summary: PASS=[0-9]+ +FAIL=[0-9]+ +TOTAL=[0-9]+ ==$' "$OUT" | tail -n 1)"
check "the summary line is present (the run reached its end)" "$([[ -n "$SUMMARY" ]] && echo 0 || echo 1)"

S_FAIL="$(printf '%s' "$SUMMARY" | sed -n 's/.* FAIL=\([0-9][0-9]*\) .*/\1/p')"
S_TOTAL="$(printf '%s' "$SUMMARY" | sed -n 's/.* TOTAL=\([0-9][0-9]*\) .*/\1/p')"
check "no row failed (FAIL=0)" "$([[ "$S_FAIL" == 0 ]] && echo 0 || echo 1)"

# A literal floor owned by THIS suite. The script's own floor (ST_MIN_ASSERTIONS) lives in the file under
# test, so a lowered floor and a deleted section travel together; this one does not. Deleting a whole
# self-test section (the api-key guard alone is 100+ assertions) takes TOTAL far below it.
MIN_SELFTEST_TOTAL=192
check "TOTAL reaches this suite's independent floor (${S_TOTAL:-?} >= ${MIN_SELFTEST_TOTAL})" \
  "$([[ -n "$S_TOTAL" && "$S_TOTAL" -ge "$MIN_SELFTEST_TOTAL" ]] && echo 0 || echo 1)"

# The rows the leaks silence or distort, and the in-script runtime leak guard.
check "row present: Stage 2 union-of-paraphrases recovers target" \
  "$(grep -qF 'PASS: paraphrase-prepass: Stage 2 union-of-paraphrases recovers target' "$OUT" && echo 0 || echo 1)"
check "row present: api-key precondition (the key rows are not vacuous)" \
  "$(grep -qF 'PASS: api-key: precondition' "$OUT" && echo 0 || echo 1)"
check "row present: api-key guard must-pass (the key section ran to its end)" \
  "$(grep -qF 'PASS: api-key guard must-pass: the key is delivered intact on stdin' "$OUT" && echo 0 || echo 1)"
check "row present: the in-script hermeticity leak guard" \
  "$(grep -qF 'PASS: hermeticity: no row invoked the fail-closed default CURL_BIN' "$OUT" && echo 0 || echo 1)"

# Second layer: zero reached the wrapper's recorder (it takes over if the script's own default is removed).
check "no call reached the wrapper's recorder (calls: $(calls_count))" "$([[ "$(calls_count)" == 0 ]] && echo 0 || echo 1)"

# ---- AT5 & Guard 4: --hybrid, --sample, pre-gate cache coverage, schema: 3, stage3_gate -----------
FIXTURE_REPO="$TESTROOT/at5-repo"
assert_fixture_dir "$FIXTURE_REPO"
mkdir -p "$FIXTURE_REPO/knowledge-base/project/learnings" "$FIXTURE_REPO/out"
for idx in $(seq -w 1 20); do
  cat > "$FIXTURE_REPO/knowledge-base/project/learnings/2026-01-${idx}-topic-${idx}.md" <<EOF
---
title: Topic ${idx} Failure Mode
description: Unique exact failure symptom token_${idx}alpha in module_${idx}
---

# Topic ${idx} Failure Mode

## Problem
Observed failure symptom token_${idx}alpha in module_${idx}.
EOF
done
{
  echo "# Knowledge Base Index"
  echo ""
  for idx in $(seq -w 1 20); do
    echo "- [Topic ${idx} Failure Mode](project/learnings/2026-01-${idx}-topic-${idx}.md)"
  done
} > "$FIXTURE_REPO/knowledge-base/INDEX.md"
(cd "$FIXTURE_REPO" && git init -q -b main && git config maintenance.auto false && git config user.email t@t && git config user.name t && git add -A && git commit -q -m "at5 fixture")

FULL_CACHE="$TESTROOT/at5-full-cache.ndjson"
PARTIAL_CACHE="$TESTROOT/at5-partial-cache.ndjson"
NULL_CACHE="$TESTROOT/at5-null-cache.ndjson"
: > "$FULL_CACHE"
: > "$PARTIAL_CACHE"
: > "$NULL_CACHE"
for idx in $(seq -w 1 20); do
  rel="knowledge-base/project/learnings/2026-01-${idx}-topic-${idx}.md"
  id_q="Unique exact failure symptom token_${idx}alpha in module_${idx}"
  lt_q="Exact failure symptom token_${idx}alpha inside module_${idx}"
  hv_q="Completely rephrased semantic problem for item_${idx}"
  jq -nc --arg path "$rel" --arg identity "$id_q" --arg light "$lt_q" --arg heavy "$hv_q" \
    '{path:$path, identity:$identity, light:$light, heavy:$heavy}' >> "$FULL_CACHE"
  if [[ "$idx" != "20" ]]; then
    jq -nc --arg path "$rel" --arg identity "$id_q" --arg light "$lt_q" --arg heavy "$hv_q" \
      '{path:$path, identity:$identity, light:$light, heavy:$heavy}' >> "$PARTIAL_CACHE"
  fi
  if [[ "$idx" == "20" ]]; then
    jq -nc --arg path "$rel" --arg identity "$id_q" --argjson light null --arg heavy "$hv_q" \
      '{path:$path, identity:$identity, light:$light, heavy:$heavy}' >> "$NULL_CACHE"
  else
    jq -nc --arg path "$rel" --arg identity "$id_q" --arg light "$lt_q" --arg heavy "$hv_q" \
      '{path:$path, identity:$identity, light:$light, heavy:$heavy}' >> "$NULL_CACHE"
  fi
done

STUB_HYBRID_PASS="$TESTROOT/stub-hybrid-pass.mjs"
cat > "$STUB_HYBRID_PASS" <<'JSEOF'
import readline from "node:readline";
const argv = process.argv.slice(2);
const need = ["batch-bench", "--scope", "learnings", "--limit", "20", "--strict-semantic"];
for (const tok of need) {
  if (!argv.includes(tok)) {
    process.stderr.write(`stub-hybrid-pass missing required argv token: ${tok}\n`);
    process.exit(2);
  }
}
const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
for await (const line of rl) {
  if (!line.trim()) continue;
  const req = JSON.parse(line);
  // Rank target #1 for identity/light and for 14/20 heavy (0.70 >= 0.40); miss last 6 heavy (null ranks)
  const m = /2026-01-(\d+)-/.exec(req.id);
  const num = m ? Number(m[1]) : 99;
  const hit = req.variant !== "heavy" || num <= 14;
  process.stdout.write(JSON.stringify({
    id: req.id,
    variant: req.variant,
    paths: hit ? [req.id] : ["knowledge-base/project/learnings/2026-01-01-topic-01.md"],
    degraded: false,
  }) + "\n");
}
JSEOF

STUB_HYBRID_DEGRADED="$TESTROOT/stub-hybrid-degraded.mjs"
cat > "$STUB_HYBRID_DEGRADED" <<'JSEOF'
import readline from "node:readline";
const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
for await (const line of rl) {
  if (!line.trim()) continue;
  const req = JSON.parse(line);
  process.stdout.write(JSON.stringify({
    id: req.id,
    variant: req.variant,
    paths: [req.id],
    degraded: true,
  }) + "\n");
}
JSEOF

STUB_HYBRID_LOW_HEAVY="$TESTROOT/stub-hybrid-low-heavy.mjs"
cat > "$STUB_HYBRID_LOW_HEAVY" <<'JSEOF'
import readline from "node:readline";
const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
for await (const line of rl) {
  if (!line.trim()) continue;
  const req = JSON.parse(line);
  // Heavy hits only 4/20 (0.20 < 0.40) -> gate MUST fail
  const m = /2026-01-(\d+)-/.exec(req.id);
  const num = m ? Number(m[1]) : 99;
  const hit = req.variant !== "heavy" || num <= 4;
  process.stdout.write(JSON.stringify({
    id: req.id,
    variant: req.variant,
    paths: hit ? [req.id] : [],
    degraded: false,
  }) + "\n");
}
JSEOF

STUB_HYBRID_REGRESS_ID="$TESTROOT/stub-hybrid-regress-id.mjs"
cat > "$STUB_HYBRID_REGRESS_ID" <<'JSEOF'
import readline from "node:readline";
const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
for await (const line of rl) {
  if (!line.trim()) continue;
  const req = JSON.parse(line);
  // Guard 4 M4: precondition-holds-property-fails: heavy=0.70 >= 0.40, BUT identity=0.50 (regresses > 0.02!)
  const m = /2026-01-(\d+)-/.exec(req.id);
  const num = m ? Number(m[1]) : 99;
  const hit = req.variant === "heavy" ? num <= 14 : (req.variant === "identity" ? num <= 10 : true);
  process.stdout.write(JSON.stringify({
    id: req.id,
    variant: req.variant,
    paths: hit ? [req.id] : [],
    degraded: false,
  }) + "\n");
}
JSEOF

AT5_OUT_DIR="$FIXTURE_REPO/out-pass"
mkdir -p "$AT5_OUT_DIR"
AT5_PASS_LOG="$TESTROOT/at5-pass.log"
(
  cd "$FIXTURE_REPO" && \
  env -i PATH="$PATH" HOME="$HOME_DIR" TMPDIR="$WEIRD_TMP" LC_ALL=C \
    OUTPUT_DIR="$AT5_OUT_DIR" HYBRID_CLI="$STUB_HYBRID_PASS" \
    bash "$SCRIPT" --confirm --hybrid --corpus-count-override 200 --cache-paraphrases "$FULL_CACHE" --metrics-only
) > "$AT5_PASS_LOG" 2>&1
AT5_PASS_RC=$?
check "AT5: full-coverage warm cache + passing hybrid exits 0" "$([[ "$AT5_PASS_RC" == 0 ]] && echo 0 || echo 1)"

AT5_JSON="$(find "$AT5_OUT_DIR" -maxdepth 1 -name 'learning-retrieval-metrics-*.json' | awk 'NR == 1')"
AT5_MD_COUNT="$(find "$AT5_OUT_DIR" -name '*.md' | wc -l | tr -d ' ')"
check "AT5: --metrics-only writes JSON in OUTPUT_DIR and zero markdown files" "$([[ -f "$AT5_JSON" && "$AT5_MD_COUNT" == "0" ]] && echo 0 || echo 1)"

AT5_SCHEMA_OK=1
if [[ -f "$AT5_JSON" ]]; then
  if jq -e '
    .schema == 3
    and .stage3_gate.passed == true
    and (.stage3_gate.r5_heavy_hybrid >= 0.40)
    and (.stage3_gate.r5_heavy_ci95_low > 0)
    and (.stage3_gate.degraded_count == 0)
    and (.hybrid_config.model_id | type == "string" and length > 0)
    and (.hybrid_config.max_embedded_chunks_per_doc == 6)
    and (.sampled_query_count == 20)
    and (.sample_seed | type == "string" and length > 0)
    and (.gap_hybrid_vs_grep == .stage3_gate.gap_hybrid_vs_grep)
    and (.gap_hybrid_vs_grep > 0)
    and has("generated_at") and has("corpus_count") and has("model_id") and has("prompts")
    and has("extraction_stats") and has("api_stats") and has("cost_estimate_usd")
    and has("r5") and has("r10") and has("mrr") and has("gap_honesty") and has("gap_skill_roi")
    and has("fixture_seeds") and has("worst_n") and has("bucket")
    and has("r5_identity") and has("r5_light") and has("r5_heavy")
  ' "$AT5_JSON" >/dev/null 2>&1; then
    AT5_SCHEMA_OK=0
  fi
fi
check "AT5: schema:3 preserves all 19 schema:2 keys + valid stage3_gate + hybrid_config + Wilson CI" "$AT5_SCHEMA_OK"

# Guard 4 M2: partial cache or null-field cache must NOT zero out cost gate on N=5000
AT5_PARTIAL_RC=0
AT5_PARTIAL_LOG="$TESTROOT/at5-partial.log"
(
  cd "$FIXTURE_REPO" && \
  env -i PATH="$PATH" HOME="$HOME_DIR" TMPDIR="$WEIRD_TMP" LC_ALL=C \
    OUTPUT_DIR="$AT5_OUT_DIR" HYBRID_CLI="$STUB_HYBRID_PASS" \
    bash "$SCRIPT" --confirm --hybrid --corpus-count-override 5000 --cache-paraphrases "$PARTIAL_CACHE" --metrics-only
) > "$AT5_PARTIAL_LOG" 2>&1 || AT5_PARTIAL_RC=$?
check "AT5-G4M2: partial cache missing 1 path is rejected at cost gate" \
  "$([[ "$AT5_PARTIAL_RC" != 0 ]] && grep -q "exceeds" "$AT5_PARTIAL_LOG" && echo 0 || echo 1)"

AT5_NULL_RC=0
AT5_NULL_LOG="$TESTROOT/at5-null.log"
(
  cd "$FIXTURE_REPO" && \
  env -i PATH="$PATH" HOME="$HOME_DIR" TMPDIR="$WEIRD_TMP" LC_ALL=C \
    OUTPUT_DIR="$AT5_OUT_DIR" HYBRID_CLI="$STUB_HYBRID_PASS" \
    bash "$SCRIPT" --confirm --hybrid --corpus-count-override 5000 --cache-paraphrases "$NULL_CACHE" --metrics-only
) > "$AT5_NULL_LOG" 2>&1 || AT5_NULL_RC=$?
check "AT5-G4M2: cache with null .light field is rejected at cost gate" \
  "$([[ "$AT5_NULL_RC" != 0 ]] && grep -q "exceeds" "$AT5_NULL_LOG" && echo 0 || echo 1)"

# Guard 4 M3: R@5(heavy, hybrid) < 0.40 exits non-zero AND records stage3_gate.passed == false
AT5_LOW_DIR="$FIXTURE_REPO/out-low"
mkdir -p "$AT5_LOW_DIR"
AT5_LOW_RC=0
(
  cd "$FIXTURE_REPO" && \
  env -i PATH="$PATH" HOME="$HOME_DIR" TMPDIR="$WEIRD_TMP" LC_ALL=C \
    OUTPUT_DIR="$AT5_LOW_DIR" HYBRID_CLI="$STUB_HYBRID_LOW_HEAVY" \
    bash "$SCRIPT" --confirm --hybrid --corpus-count-override 200 --cache-paraphrases "$FULL_CACHE" --metrics-only
) >/dev/null 2>&1 || AT5_LOW_RC=$?
AT5_LOW_JSON="$(find "$AT5_LOW_DIR" -maxdepth 1 -name 'learning-retrieval-metrics-*.json' | awk 'NR == 1')"
check "AT5-G4M3: R@5(heavy, hybrid) < 0.40 exits non-zero with stage3_gate.passed==false" \
  "$([[ "$AT5_LOW_RC" != 0 && -f "$AT5_LOW_JSON" ]] && jq -e '.stage3_gate.passed == false and .stage3_gate.r5_heavy_hybrid < 0.40' "$AT5_LOW_JSON" >/dev/null 2>&1 && echo 0 || echo 1)"

# Guard 4 M4: precondition-holds-property-fails (heavy >= 0.40 BUT identity regresses > 0.02) exits non-zero
AT5_REG_DIR="$FIXTURE_REPO/out-reg"
mkdir -p "$AT5_REG_DIR"
AT5_REG_RC=0
(
  cd "$FIXTURE_REPO" && \
  env -i PATH="$PATH" HOME="$HOME_DIR" TMPDIR="$WEIRD_TMP" LC_ALL=C \
    OUTPUT_DIR="$AT5_REG_DIR" HYBRID_CLI="$STUB_HYBRID_REGRESS_ID" \
    bash "$SCRIPT" --confirm --hybrid --corpus-count-override 200 --cache-paraphrases "$FULL_CACHE" --metrics-only
) >/dev/null 2>&1 || AT5_REG_RC=$?
AT5_REG_JSON="$(find "$AT5_REG_DIR" -maxdepth 1 -name 'learning-retrieval-metrics-*.json' | awk 'NR == 1')"
check "AT5-G4M4: heavy>=0.40 with delta_identity <= -0.02 exits non-zero with stage3_gate.passed==false" \
  "$([[ "$AT5_REG_RC" != 0 && -f "$AT5_REG_JSON" ]] && jq -e '.stage3_gate.passed == false and .stage3_gate.r5_heavy_hybrid >= 0.40 and .stage3_gate.delta_identity <= -0.02' "$AT5_REG_JSON" >/dev/null 2>&1 && echo 0 || echo 1)"

# Deterministic --sample 10 filters Phase 3 to exact sampled_query_count == 10 against superset cache
AT5_SAMPLE_DIR="$FIXTURE_REPO/out-sample"
mkdir -p "$AT5_SAMPLE_DIR"
AT5_SAMPLE_RC=0
(
  cd "$FIXTURE_REPO" && \
  env -i PATH="$PATH" HOME="$HOME_DIR" TMPDIR="$WEIRD_TMP" LC_ALL=C \
    OUTPUT_DIR="$AT5_SAMPLE_DIR" HYBRID_CLI="$STUB_HYBRID_PASS" \
    bash "$SCRIPT" --confirm --hybrid --sample 10 --corpus-count-override 200 --cache-paraphrases "$FULL_CACHE" --metrics-only
) >/dev/null 2>&1 || AT5_SAMPLE_RC=$?
AT5_SAMPLE_JSON="$(find "$AT5_SAMPLE_DIR" -maxdepth 1 -name 'learning-retrieval-metrics-*.json' | awk 'NR == 1')"
check "AT5-sample: --sample 10 filters Phase 3 to exact sampled_query_count==10 against 20-file superset cache" \
  "$([[ "$AT5_SAMPLE_RC" == 0 && -f "$AT5_SAMPLE_JSON" ]] && jq -e '.sampled_query_count == 10 and .corpus_count == 20 and .stage3_gate.passed == true' "$AT5_SAMPLE_JSON" >/dev/null 2>&1 && echo 0 || echo 1)"

# End-to-end degraded: true from hybrid CLI must exit non-zero with degraded_count > 0
AT5_DEG_DIR="$FIXTURE_REPO/out-deg"
mkdir -p "$AT5_DEG_DIR"
AT5_DEG_RC=0
(
  cd "$FIXTURE_REPO" && \
  env -i PATH="$PATH" HOME="$HOME_DIR" TMPDIR="$WEIRD_TMP" LC_ALL=C \
    OUTPUT_DIR="$AT5_DEG_DIR" HYBRID_CLI="$STUB_HYBRID_DEGRADED" \
    bash "$SCRIPT" --confirm --hybrid --corpus-count-override 200 --cache-paraphrases "$FULL_CACHE" --metrics-only
) >/dev/null 2>&1 || AT5_DEG_RC=$?
AT5_DEG_JSON="$(find "$AT5_DEG_DIR" -maxdepth 1 -name 'learning-retrieval-metrics-*.json' | awk 'NR == 1')"
check "AT5-degraded: degraded:true from hybrid CLI fails stage3_gate non-zero" \
  "$([[ "$AT5_DEG_RC" != 0 && -f "$AT5_DEG_JSON" ]] && jq -e '.stage3_gate.passed == false and .stage3_gate.degraded_count > 0' "$AT5_DEG_JSON" >/dev/null 2>&1 && echo 0 || echo 1)"

# Non-metrics-only --confirm --hybrid MUST still enforce stage3_gate exit-1 (isolated copy so diagnostic .md never pollutes $FIXTURE_REPO)
AT5_FULL_FAIL_FIXTURE="$TESTROOT/fixture-full-fail"
cp -R "$FIXTURE_REPO" "$AT5_FULL_FAIL_FIXTURE"
AT5_FULL_FAIL_DIR="$AT5_FULL_FAIL_FIXTURE/out-full-fail"
mkdir -p "$AT5_FULL_FAIL_DIR"
AT5_FULL_FAIL_LOG="$TESTROOT/at5-full-fail.log"
AT5_FULL_FAIL_RC=0
(
  cd "$AT5_FULL_FAIL_FIXTURE" && \
  env -i PATH="$PATH" HOME="$HOME_DIR" TMPDIR="$WEIRD_TMP" LC_ALL=C \
    OUTPUT_DIR="$AT5_FULL_FAIL_DIR" HYBRID_CLI="$STUB_HYBRID_LOW_HEAVY" \
    bash "$SCRIPT" --confirm --hybrid --corpus-count-override 200 --cache-paraphrases "$FULL_CACHE"
) >"$AT5_FULL_FAIL_LOG" 2>&1 || AT5_FULL_FAIL_RC=$?
AT5_FULL_FAIL_JSON="$(find "$AT5_FULL_FAIL_DIR" -maxdepth 1 -name 'learning-retrieval-metrics-*.json' | awk 'NR == 1')"
AT5_FULL_FAIL_MD="$(find "$AT5_FULL_FAIL_FIXTURE/knowledge-base/project/learnings" -maxdepth 1 -name '*-retrieval-diagnostic-findings.md' | awk 'NR == 1')"
check "AT5-fullmode-gate: failing stage3_gate exits non-zero even without --metrics-only (with diagnostic MD + JSON)" \
  "$([[ "$AT5_FULL_FAIL_RC" != 0 && -f "$AT5_FULL_FAIL_JSON" && -f "$AT5_FULL_FAIL_MD" ]] && grep -q 'Stage 3 retrieval gate FAILED' "$AT5_FULL_FAIL_LOG" && jq -e '.stage3_gate.passed == false' "$AT5_FULL_FAIL_JSON" >/dev/null 2>&1 && echo 0 || echo 1)"

# NO_PARAPHRASE=1 under --hybrid: even with ANTHROPIC_API_KEY exported, zero curl calls fire
AT5_NOPARA_DIR="$FIXTURE_REPO/out-nopara"
mkdir -p "$AT5_NOPARA_DIR"
AT5_CURL_BEFORE="$(calls_count)"
AT5_NOPARA_RC=0
(
  cd "$FIXTURE_REPO" && \
  env -i PATH="$PATH" HOME="$HOME_DIR" TMPDIR="$WEIRD_TMP" LC_ALL=C \
    ANTHROPIC_API_KEY="$SYNTH_KEY" CURL_BIN="$REC" \
    OUTPUT_DIR="$AT5_NOPARA_DIR" HYBRID_CLI="$STUB_HYBRID_PASS" \
    bash "$SCRIPT" --confirm --hybrid --sample 5 --corpus-count-override 200 --cache-paraphrases "$FULL_CACHE" --metrics-only
) >/dev/null 2>&1 || AT5_NOPARA_RC=$?
AT5_CURL_AFTER="$(calls_count)"
check "AT5-no-paraphrase: --hybrid forces NO_PARAPHRASE=1 (0 curl calls with ANTHROPIC_API_KEY set)" \
  "$([[ "$AT5_NOPARA_RC" == 0 && "$AT5_CURL_BEFORE" == "$AT5_CURL_AFTER" ]] && echo 0 || echo 1)"

# Historical Stage 2 paraphrase bench reproducibility: retain SENSITIVE_QUERY_REGEX (#13310).
check "historical-bench: retains SENSITIVE_QUERY_REGEX for Stage 2 paraphrase bench reproducibility" \
  "$(grep -q '^SENSITIVE_QUERY_REGEX=' "$SCRIPT" && echo 0 || echo 1)"

# Floor on this suite's own assertions, reported with printf + exit (never through the helpers it guards).
MIN_CASES=22
TOTAL_CHECKS=$((PASS + FAIL))
if (( TOTAL_CHECKS < MIN_CASES )); then
  printf '[FAIL] only %s assertions ran (floor %s)\n' "$TOTAL_CHECKS" "$MIN_CASES" >&2
  exit 1
fi

printf '\n== %s passed, %s failed ==\n' "$PASS" "$FAIL"
if (( FAIL > 0 )); then
  echo "---- self-test output tail ----" >&2
  tail -n 15 "$OUT" >&2
  exit 1
fi
exit 0
