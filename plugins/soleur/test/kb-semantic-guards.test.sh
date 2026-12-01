#!/usr/bin/env bash
# Zero-node_modules offline guard suite for Stage 1 kb-semantic (Guards 1-3).
# Runs under real `node` (>=22.13, built-in node:sqlite FTS5) in `test-scripts`
# without installing plugins/soleur/lib/kb-semantic/node_modules.
export TMPDIR="${TMPDIR:-/var/tmp}"

set -uo pipefail

SANDBOX=$(mktemp -d -t kb-semantic-guards.XXXXXXXX) || {
  printf '[FATAL] mktemp failed\n' >&2
  exit 2
}
trap 'rm -rf "$SANDBOX"' EXIT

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

# Scrub inherited GIT_* vars so git fixtures never touch the caller's repo.
for _v in $(env | awk -F= '/^GIT_/ {print $1}'); do
  unset "$_v"
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
LIB_DIR="$REPO_ROOT/plugins/soleur/lib/kb-semantic"
CLI="$REPO_ROOT/plugins/soleur/lib/kb-semantic-cli.mjs"
GEN_KB_INDEX="$REPO_ROOT/scripts/generate-kb-index.sh"

passes=0
fails=0
CASES_RUN=0
FAILED=()
pass() { passes=$((passes + 1)); echo "  PASS: $1"; }
fail() { fails=$((fails + 1)); FAILED+=("$1"); echo "  FAIL: $1" >&2; }

# INSTRUMENT SELF-TEST — verify both verdict helpers move their counters.
_iv_p="$passes"; _iv_f="$fails"; _iv_n="${#FAILED[@]}"
{ pass "self-test"; fail "self-test"; } >/dev/null 2>&1
if [[ "$passes" -ne $((_iv_p + 1)) || "$fails" -ne $((_iv_f + 1)) || "${#FAILED[@]}" -ne $((_iv_n + 1)) ]]; then
  printf '[FATAL] instrument self-test: verdict helpers did not both record\n' >&2
  exit 1
fi
passes=0; fails=0; FAILED=(); CASES_RUN=0

echo "=== kb-semantic Guards 1-3 (zero-node_modules real-Node suite) ==="

# ── Case 1: Syntax-anchored static check — zero homedir() / process.env.HOME in offline core + CLI ──
CASES_RUN=$((CASES_RUN + 1))
if [[ -r "$LIB_DIR/paths.mjs" && -r "$LIB_DIR/store.mjs" && -r "$LIB_DIR/embedder.mjs" && -r "$LIB_DIR/search.mjs" && -r "$CLI" ]] \
   && ! grep -nE '(^|[^a-zA-Z0-9_])(os\.homedir|homedir\s*\(|process\.env\.HOME\b|process\.env\[['"'"'"]HOME['"'"'"]\])' \
    "$LIB_DIR/paths.mjs" "$LIB_DIR/store.mjs" "$LIB_DIR/embedder.mjs" "$LIB_DIR/search.mjs" "$CLI" >/dev/null 2>&1; then
  pass "G1-static: zero homedir() / process.env.HOME reads in kb-semantic core + CLI"
else
  fail "G1-static: missing file or found homedir() / process.env.HOME in kb-semantic source"
fi

# ── Case 2: Syntax-anchored static check — offline core has zero HTTP/fetch/CLI stdout writes ──
CASES_RUN=$((CASES_RUN + 1))
if [[ -r "$LIB_DIR/paths.mjs" && -r "$LIB_DIR/store.mjs" && -r "$LIB_DIR/embedder.mjs" && -r "$LIB_DIR/search.mjs" ]] \
   && ! grep -nE '(^|[^a-zA-Z0-9_])(fetch\s*\(|process\.stdout\.write|console\.log\s*\()' \
    "$LIB_DIR/paths.mjs" "$LIB_DIR/store.mjs" "$LIB_DIR/embedder.mjs" "$LIB_DIR/search.mjs" >/dev/null 2>&1; then
  pass "G2-static: 4 offline-core modules have zero fetch(), console.log(), or process.stdout.write()"
else
  fail "G2-static: missing file or offline-core module called fetch/console.log/process.stdout.write"
fi

# ── Case 3: Syntax-anchored static check — embedder sets allowRemoteModels=false, useFSCache=false, HF_HUB_DISABLE_TELEMETRY=1 ──
CASES_RUN=$((CASES_RUN + 1))
if grep -qE '^\s*env\.allowRemoteModels\s*=\s*false;' "$LIB_DIR/embedder.mjs" \
   && grep -qE '^\s*env\.useFSCache\s*=\s*false;' "$LIB_DIR/embedder.mjs" \
   && grep -qE '^\s*process\.env\.HF_HUB_DISABLE_TELEMETRY\s*=\s*"1";' "$LIB_DIR/embedder.mjs"; then
  pass "G2-static: embedder.mjs pins allowRemoteModels=false, useFSCache=false, HF_HUB_DISABLE_TELEMETRY=1"
else
  fail "G2-static: embedder.mjs missing offline / no-FSCache / telemetry-disable assignments"
fi

# ── Case 4: Real Node — RT4 bare git repo skip vs plain non-git dir (with spaces) ──
BARE_WS="$SANDBOX/bare-repo.git"
assert_fixture_dir "$BARE_WS"
git init --bare -q "$BARE_WS"
CASES_RUN=$((CASES_RUN + 1))
bare_out=""
bare_rc=0
bare_out=$(node "$CLI" index --workspace "$BARE_WS" --json 2>/dev/null) || bare_rc=$?
if [[ "$bare_rc" -eq 0 && "$bare_out" == *'"skipped":true'* && ! -e "$BARE_WS/.soleur" ]]; then
  pass "G1-RT4: bare git repo returns skipped:true (exit 0) and creates zero .soleur/"
else
  fail "G1-RT4: bare git repo unexpected rc=$bare_rc out=$bare_out"
fi

# ── Case 5: Real Node — Must-PASS non-canonical plain non-git dir with spaces + nested spec ──
SPACE_WS="$SANDBOX/my plain workspace"
assert_fixture_dir "$SPACE_WS"
mkdir -p "$SPACE_WS/knowledge-base/project/specs/feat-demo/sub"
printf '# Nested\nDurable nested specification notes.\n' > "$SPACE_WS/knowledge-base/project/specs/feat-demo/sub/notes.md"
CASES_RUN=$((CASES_RUN + 1))
space_out=""
space_rc=0
space_out=$(node "$CLI" index --workspace "$SPACE_WS" --scope all --json 2>/dev/null) || space_rc=$?
if [[ "$space_rc" -eq 0 && "$space_out" == *'"indexed":1'* && -f "$SPACE_WS/.soleur/.gitignore" ]]; then
  pass "G1-must-pass: plain non-git dir with spaces indexes nested spec and writes .soleur/.gitignore"
else
  fail "G1-must-pass: space workspace failed rc=$space_rc out=$space_out"
fi

# ── Case 6: Real Node — fresh git init customer repo (no root .gitignore) ignores .soleur/cache/kb-semantic/index.sqlite ──
CUST_WS="$SANDBOX/customer-repo"
assert_fixture_dir "$CUST_WS"
mkdir -p "$CUST_WS/knowledge-base/project/learnings"
git -C "$CUST_WS" init -q -b main
printf '# Lesson\nCustomer learning content.\n' > "$CUST_WS/knowledge-base/project/learnings/lesson.md"
node "$CLI" index --workspace "$CUST_WS" --scope learnings --json >/dev/null 2>&1 || true
CASES_RUN=$((CASES_RUN + 1))
ci_rc=0
git -C "$CUST_WS" check-ignore -q -- ".soleur/cache/kb-semantic/index.sqlite" || ci_rc=$?
if [[ "$ci_rc" -eq 0 ]]; then
  pass "G1-customer-gitignore: fresh git init repo self-ignores .soleur/cache/kb-semantic/index.sqlite"
else
  fail "G1-customer-gitignore: git check-ignore returned $ci_rc (missing .soleur/.gitignore self-guard)"
fi

# ── Case 7: Real Node — AT3 ADR-174 + INDEX.md parity against live scripts/generate-kb-index.sh ──
PARITY_WS="$SANDBOX/parity-ws"
assert_fixture_dir "$PARITY_WS"
mkdir -p "$PARITY_WS/knowledge-base/project/learnings/archive" \
         "$PARITY_WS/knowledge-base/project/specs/feat-a/nested" \
         "$PARITY_WS/knowledge-base/engineering/architecture/decisions"
printf '# Index\n' > "$PARITY_WS/knowledge-base/INDEX.md"
printf '# Active Learning\nBody\n' > "$PARITY_WS/knowledge-base/project/learnings/active.md"
printf '# Archived Learning\nOld\n' > "$PARITY_WS/knowledge-base/project/learnings/archive/old.md"
printf '# Scratch\nTemp\n' > "$PARITY_WS/knowledge-base/project/specs/feat-a/session-state.md"
printf '# Spec\nReal spec\n' > "$PARITY_WS/knowledge-base/project/specs/feat-a/spec.md"
printf '# Tasks\nReal tasks\n' > "$PARITY_WS/knowledge-base/project/specs/feat-a/tasks.md"
printf '# Design\nNested doc\n' > "$PARITY_WS/knowledge-base/project/specs/feat-a/nested/design.md"
printf '# ADR\nDecision\n' > "$PARITY_WS/knowledge-base/engineering/architecture/decisions/ADR-001-test.md"

CASES_RUN=$((CASES_RUN + 1))
expected_oracle="$SANDBOX/oracle-files.txt"
actual_files="$SANDBOX/actual-files.txt"
oracle_out="$SANDBOX/oracle-out"
mkdir -p "$oracle_out"
KB_DIR="$PARITY_WS/knowledge-base" bash "$GEN_KB_INDEX" --out "$oracle_out" >/dev/null 2>&1 || true
# Extract the exact relative paths indexed by generate-kb-index.sh (from INDEX.md markdown links)
grep -oE '\[[^]]+\]\([^)]+\.md\)' "$oracle_out/INDEX.md" \
  | sed -E 's/^\[[^]]+\]\(([^)]+)\)$/knowledge-base\/\1/' \
  | LC_ALL=C sort -u > "$expected_oracle"
node --input-type=module -e '
  import { pathToFileURL } from "node:url";
  const { collectIndexableMarkdownFiles } = await import(pathToFileURL(process.argv[1]).href);
  const files = collectIndexableMarkdownFiles(process.argv[2], "all");
  for (const f of files) console.log(f.relPath);
' "$LIB_DIR/paths.mjs" "$PARITY_WS" > "$actual_files"
if [[ -s "$expected_oracle" ]] && diff -u "$expected_oracle" "$actual_files" >/dev/null 2>&1; then
  pass "G3-AT3: collectIndexableMarkdownFiles matches live generate-kb-index.sh ADR-174 + INDEX.md set"
else
  fail "G3-AT3: parity mismatch vs generate-kb-index.sh"
fi

# ── Case 8: Real Node — RT2 corrupt DB + stale -wal atomic rebuild + PRAGMA checks ──
CORRUPT_WS="$SANDBOX/corrupt-ws"
assert_fixture_dir "$CORRUPT_WS"
mkdir -p "$CORRUPT_WS/.soleur/cache/kb-semantic" "$CORRUPT_WS/knowledge-base/project/learnings"
printf '# Healthy\nReal content after rebuild\n' > "$CORRUPT_WS/knowledge-base/project/learnings/healthy.md"
printf 'NOT A VALID SQLITE DATABASE HEADER GARBAGE' > "$CORRUPT_WS/.soleur/cache/kb-semantic/index.sqlite"
printf 'STALE WAL GARBAGE' > "$CORRUPT_WS/.soleur/cache/kb-semantic/index.sqlite-wal"
CASES_RUN=$((CASES_RUN + 1))
rt2_out=""
rt2_rc=0
rt2_out=$(node --input-type=module -e '
  import { existsSync, statSync } from "node:fs";
  import { pathToFileURL } from "node:url";
  const { openStore, syncCorpus } = await import(pathToFileURL(process.argv[1]).href);
  const s = openStore({ workspaceRoot: process.argv[2], modelId: "Xenova/bge-small-en-v1.5" });
  const jm = s.db.prepare("PRAGMA journal_mode").get().journal_mode;
  const sd = s.db.prepare("PRAGMA secure_delete").get().secure_delete;
  const av = s.db.prepare("PRAGMA auto_vacuum").get().auto_vacuum;
  const bt = s.db.prepare("PRAGMA busy_timeout").get().timeout;
  const walExists = existsSync(s.dbPath + "-wal");
  const mode = statSync(s.dbPath).mode & 0o777;
  await syncCorpus(s, { scope: "learnings" });
  s.close();
  console.log(JSON.stringify({ warnings: s.warnings, jm, sd, av, bt, walExists, mode }));
' "$LIB_DIR/store.mjs" "$CORRUPT_WS" 2>/dev/null) || rt2_rc=$?
if [[ "$rt2_rc" -eq 0 && "$rt2_out" == *'"walExists":false'* && "$rt2_out" == *'"jm":"delete"'* && "$rt2_out" == *'"sd":1'* && "$rt2_out" == *'"av":2'* && "$rt2_out" == *'"bt":5000'* && "$rt2_out" == *'"mode":384'* && "$rt2_out" == *'rebuilding'* ]]; then
  pass "G1-RT2: corrupt SQLite + stale -wal atomically rebuilt (0600, DELETE, secure_delete=ON, auto_vacuum=2, busy_timeout=5000)"
else
  fail "G1-RT2: corrupt rebuild/PRAGMA check failed rc=$rt2_rc out=$rt2_out"
fi

# ── Case 9: Real Node — EC3 FTS5 operator-heavy query sanitization under real node:sqlite ──
CASES_RUN=$((CASES_RUN + 1))
ec3_out=""
ec3_rc=0
ec3_out=$(node "$CLI" query 'node-sqlite ADR-174: "Postgres" (API_ERROR) NOT OR AND' --workspace "$CORRUPT_WS" --scope learnings --json 2>/dev/null) || ec3_rc=$?
if [[ "$ec3_rc" -eq 0 ]] && printf '%s' "$ec3_out" | node -e 'const d = JSON.parse(require("fs").readFileSync(0,"utf8")); if (!Array.isArray(d.results)) process.exit(1);'; then
  pass "EC3: FTS5 operator-heavy query produces valid JSON with zero SQLite syntax error"
else
  fail "EC3: FTS5 operator-heavy query failed rc=$ec3_rc out=$ec3_out"
fi

# ── Case 10: Real Node — AT4 human mode stdout WARN vs --json strict JSON vs --strict-semantic fail-loud ──
EMPTY_MODELS="$SANDBOX/empty-models"
mkdir -p "$EMPTY_MODELS"
CASES_RUN=$((CASES_RUN + 1))
human_out=""
human_rc=0
human_out=$(SOLEUR_KB_SEMANTIC_MODEL_DIR="$EMPTY_MODELS" node "$CLI" query "rebuild" --workspace "$CORRUPT_WS" --scope learnings 2>/dev/null) || human_rc=$?
if [[ "$human_rc" -eq 0 && "$human_out" == *"kb-semantic: WARN"* ]]; then
  pass "AT4-human: missing model emits visible stdout WARN and falls back to FTS5 (exit 0)"
else
  fail "AT4-human: expected exit 0 + stdout WARN, got rc=$human_rc out=$human_out"
fi

CASES_RUN=$((CASES_RUN + 1))
strict_rc=0
SOLEUR_KB_SEMANTIC_MODEL_DIR="$EMPTY_MODELS" node "$CLI" query "rebuild" --workspace "$CORRUPT_WS" --scope learnings --strict-semantic >/dev/null 2>&1 || strict_rc=$?
if [[ "$strict_rc" -ne 0 ]]; then
  pass "AT4-strict: --strict-semantic exits non-zero when model weights missing"
else
  fail "AT4-strict: --strict-semantic unexpectedly exited 0 with missing weights"
fi

# ── Case 11: Real Node — EC4 fail-loud on E_WEIGHT_SHA256_MISMATCH (even in non-strict human mode!) ──
TAMPER_MODELS="$SANDBOX/tamper-models"
assert_fixture_dir "$TAMPER_MODELS"
mkdir -p "$TAMPER_MODELS/Xenova/all-MiniLM-L6-v2/onnx"
printf 'corrupted-onnx' > "$TAMPER_MODELS/Xenova/all-MiniLM-L6-v2/onnx/model_quantized.onnx"
printf '{}' > "$TAMPER_MODELS/Xenova/all-MiniLM-L6-v2/config.json"
printf '{}' > "$TAMPER_MODELS/Xenova/all-MiniLM-L6-v2/tokenizer.json"
printf '{}' > "$TAMPER_MODELS/Xenova/all-MiniLM-L6-v2/tokenizer_config.json"
printf '{}' > "$TAMPER_MODELS/Xenova/all-MiniLM-L6-v2/special_tokens_map.json"
CASES_RUN=$((CASES_RUN + 1))
tamper_rc=0
tamper_err=""
tamper_err=$(SOLEUR_KB_SEMANTIC_MODEL_DIR="$TAMPER_MODELS" node "$CLI" query "rebuild" --workspace "$CORRUPT_WS" --scope learnings 2>&1 >/dev/null) || tamper_rc=$?
if [[ "$tamper_rc" -ne 0 && "$tamper_err" == *"E_WEIGHT_SHA256_MISMATCH"* ]]; then
  pass "G2-EC4: tampered weights fail loud with E_WEIGHT_SHA256_MISMATCH across non-strict mode"
else
  fail "G2-EC4: tampered weights did not fail loud rc=$tamper_rc err=$tamper_err"
fi

# ── Case 12: Mutation check — Guard 1 symlink refusal + knowledge-base root refusal ──
MUT_WS="$SANDBOX/mut-ws"
assert_fixture_dir "$MUT_WS"
mkdir -p "$MUT_WS/knowledge-base/project/learnings"
printf '# First\nok\n' > "$MUT_WS/knowledge-base/project/learnings/a-first.md"
ln -s /etc/hostname "$MUT_WS/knowledge-base/project/learnings/z-second.md"
CASES_RUN=$((CASES_RUN + 1))
sym_rc=0
sym_err=""
sym_err=$(node "$CLI" index --workspace "$MUT_WS" --scope learnings 2>&1 >/dev/null) || sym_rc=$?
if [[ "$sym_rc" -ne 0 && "$sym_err" == *"E_SYMLINK_REFUSED"* ]]; then
  pass "G1-M7: second-member symlink in learnings/ fails loud with E_SYMLINK_REFUSED"
else
  fail "G1-M7: symlink not refused rc=$sym_rc err=$sym_err"
fi

CASES_RUN=$((CASES_RUN + 1))
kbroot_rc=0
kbroot_err=""
kbroot_err=$(node "$CLI" index --workspace "$MUT_WS/knowledge-base" --scope learnings 2>&1 >/dev/null) || kbroot_rc=$?
if [[ "$kbroot_rc" -ne 0 && "$kbroot_err" == *"E_INVALID_WORKSPACE_ROOT"* ]]; then
  pass "G1-M2: passing knowledge-base/ as workspaceRoot fails loud with E_INVALID_WORKSPACE_ROOT"
else
  fail "G1-M2: knowledge-base/ root was not refused rc=$kbroot_rc err=$kbroot_err"
fi

# ── Case 14: Mutation check — Guard 3 chunks_fts delete-sync leaves zero ghost hits ──
DEL_WS="$SANDBOX/del-ws"
assert_fixture_dir "$DEL_WS"
mkdir -p "$DEL_WS/knowledge-base/project/learnings"
printf '# Keep\nkeep_sentinel_alpha\n' > "$DEL_WS/knowledge-base/project/learnings/keep.md"
printf '# Drop\ndrop_sentinel_omega\n' > "$DEL_WS/knowledge-base/project/learnings/drop.md"
node "$CLI" index --workspace "$DEL_WS" --scope learnings --json >/dev/null 2>&1 || true
rm -f "$DEL_WS/knowledge-base/project/learnings/drop.md"
node "$CLI" index --workspace "$DEL_WS" --scope learnings --json >/dev/null 2>&1 || true
CASES_RUN=$((CASES_RUN + 1))
ghost_out=""
ghost_out=$(SOLEUR_KB_SEMANTIC_MODEL_DIR="$EMPTY_MODELS" node "$CLI" query "drop_sentinel_omega" --workspace "$DEL_WS" --scope learnings --json 2>/dev/null || true)
if [[ "$ghost_out" == *'"results":[]'* ]]; then
  pass "G3-M5: deleted doc removed from chunks_fts with zero ghost hits"
else
  fail "G3-M5: deleted doc returned ghost hit out=$ghost_out"
fi

# ── Case 15: Guard 2 manifest size <= 45 MiB & license allowlist via real Node ──
CASES_RUN=$((CASES_RUN + 1))
if node --input-type=module -e '
  import { pathToFileURL } from "node:url";
  const { MODEL_MANIFEST, validateModelManifest, MAX_MODEL_BUNDLE_BYTES, ALLOWED_MODEL_LICENSES } = await import(pathToFileURL(process.argv[1]).href);
  validateModelManifest(MODEL_MANIFEST);
  for (const m of Object.values(MODEL_MANIFEST)) {
    if (!ALLOWED_MODEL_LICENSES.has(m.license)) process.exit(1);
    const sum = m.files.reduce((a, f) => a + f.bytes, 0);
    if (sum <= 0 || sum > MAX_MODEL_BUNDLE_BYTES) process.exit(1);
  }
' "$LIB_DIR/embedder.mjs" 2>/dev/null; then
  pass "G2-manifest: MODEL_MANIFEST passes <=45 MiB size cap and MIT/Apache-2.0 allowlist"
else
  fail "G2-manifest: MODEL_MANIFEST validation failed"
fi

echo ""
echo "kb-semantic-guards.test.sh: cases_run=$CASES_RUN passes=$passes fails=$fails ledger=${#FAILED[@]}"

# ADR-193: conservation FIRST, then threshold IMMEDIATELY above floor check (direct printf + exit 1).
if [[ $((passes + fails)) -ne "$CASES_RUN" ]]; then
  printf '[FATAL] accounting: passes+fails (%d) != CASES_RUN (%d)\n' "$((passes + fails))" "$CASES_RUN" >&2
  exit 1
fi
MIN_CASES=16
if [[ "$CASES_RUN" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: only %d case(s) ran, floor is %d\n' "$CASES_RUN" "$MIN_CASES" >&2
  exit 1
fi
[[ "$fails" -eq 0 ]] || exit 1
