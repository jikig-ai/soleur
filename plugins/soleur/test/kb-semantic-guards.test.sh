#!/usr/bin/env bash
# Zero-node_modules offline guard suite for Stage 1 kb-semantic (Guards 1-3).
# Runs under real `node` (>=22.13, built-in node:sqlite FTS5) in `test-scripts`
# without installing plugins/soleur/lib/kb-semantic/node_modules.
export TMPDIR="${TMPDIR:-/var/tmp}"

set -uo pipefail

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

SANDBOX=$(mktemp -d -t kb-semantic-guards.XXXXXXXX) || {
  printf '[FATAL] mktemp failed\n' >&2
  exit 2
}
assert_fixture_dir "$SANDBOX"
cleanup() { rm -rf "$SANDBOX"; }
trap cleanup EXIT
trap 'cleanup; trap - INT; kill -INT $$' INT
trap 'cleanup; trap - TERM; kill -TERM $$' TERM
trap 'cleanup; trap - HUP; kill -HUP $$' HUP

# Scrub inherited GIT_* vars and SOLEUR_KB_SEMANTIC_MODEL_DIR for full hermeticity.
for _v in $(compgen -e | grep '^GIT_' || true); do
  unset "$_v"
done
unset SOLEUR_KB_SEMANTIC_MODEL_DIR

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
LIB_DIR="$REPO_ROOT/plugins/soleur/lib/kb-semantic"
CLI="$REPO_ROOT/plugins/soleur/lib/kb-semantic-cli.mjs"
GEN_KB_INDEX="$REPO_ROOT/scripts/generate-kb-index.sh"
PROBE_SCRIPT="$REPO_ROOT/scripts/probe-kb-semantic-stage1.sh"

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

# ── Case 1: Comment-stripped static check across ALL JS/TS files in kb-semantic/ (recursive, excl. node_modules) + CLI — zero $HOME reads ──
CASES_RUN=$((CASES_RUN + 1))
if python3 - "$LIB_DIR" "$CLI" <<'PYEOF'
import os, re, sys

lib_dir, cli = sys.argv[1], sys.argv[2]
exts = (".mjs", ".js", ".cjs", ".mts", ".ts")
files = []
for root, dirs, names in os.walk(lib_dir):
    dirs[:] = sorted(d for d in dirs if d != "node_modules")
    for name in sorted(names):
        if name.endswith(exts):
            files.append(os.path.join(root, name))
if len(files) < 4 or not os.path.isfile(cli):
    sys.exit(1)
files.append(cli)

# Tokenize single-line strings, template literals, and comments so neither comments nor apostrophes in template literals desync scanning.
token_re = re.compile(r'"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\'|`(?:\\.|[^`\\])*`|/\*[\s\S]*?\*/|//[^\n]*')
def strip_comments(src):
    return token_re.sub(lambda m: m.group(0) if m.group(0)[0] in ('"', "'", "`") else "", src)

# Note: buildCleanGitEnv() in paths.mjs explicitly strips `k === "HOME" || k === "XDG_CONFIG_HOME"`
# without reading process.env.HOME; match actual $HOME reading APIs and env accesses.
forbidden = re.compile(
    r'(?:^|[^a-zA-Z0-9_])(?:os\.homedir|homedir\s*\(|userInfo\s*\(|process\.env\.HOME\b|'
    r'process\.env\[[\'"]HOME[\'"]\]|process\.env\.XDG_CACHE_HOME\b|\{\s*[^}]*\bHOME\b[^}]*\}\s*=\s*process\.env)'
)
for path in files:
    with open(path, "r", encoding="utf-8") as fh:
        code = strip_comments(fh.read())
    if forbidden.search(code):
        print(f"forbidden $HOME read in {path}", file=sys.stderr)
        sys.exit(1)
PYEOF
then
  pass "G1-static: zero homedir() / userInfo() / process.env.HOME reads across all kb-semantic modules + CLI"
else
  fail "G1-static: missing module or found forbidden \$HOME read in kb-semantic source"
fi

# ── Case 2: Comment-stripped static check across ALL offline-core modules (recursive, excl. node_modules) — zero network egress & zero stdout writes ──
CASES_RUN=$((CASES_RUN + 1))
if python3 - "$LIB_DIR" <<'PYEOF'
import os, re, sys

lib_dir = sys.argv[1]
exts = (".mjs", ".js", ".cjs", ".mts", ".ts")
files = []
for root, dirs, names in os.walk(lib_dir):
    dirs[:] = sorted(d for d in dirs if d != "node_modules")
    for name in sorted(names):
        if name.endswith(exts):
            files.append(os.path.join(root, name))
if len(files) < 4:
    sys.exit(1)

token_re = re.compile(r'"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\'|`(?:\\.|[^`\\])*`|/\*[\s\S]*?\*/|//[^\n]*')
def strip_comments(src):
    return token_re.sub(lambda m: m.group(0) if m.group(0)[0] in ('"', "'", "`") else "", src)

forbidden = re.compile(
    r'(?:^|[^a-zA-Z0-9_])(?:fetch\s*\(|globalThis\.fetch\b|globalThis\[[\'"]fetch[\'"]\]|WebSocket\b|undici\b|'
    r'node:(?:https?|http2|net|tls|dgram|dns)\b|'
    r'(?:from|import\s*\(|require\s*\()\s*[\'"](?:https?|http2|net|tls|dgram|dns)[\'"]|'
    r'process\.stdout\.write|console\.(?:log|info|dir|table|debug)\s*\()'
)
for path in files:
    with open(path, "r", encoding="utf-8") as fh:
        code = strip_comments(fh.read())
    if forbidden.search(code):
        print(f"forbidden network/stdout token in {path}", file=sys.stderr)
        sys.exit(1)
PYEOF
then
  pass "G2-static: all offline-core modules have zero network APIs or stdout/console writes"
else
  fail "G2-static: missing module or offline-core module referenced network/stdout API"
fi

# ── Case 3: Comment-stripped & string-masked static check — embedder sets offline pins in order with no override ──
CASES_RUN=$((CASES_RUN + 1))
if python3 - "$LIB_DIR/embedder.mjs" <<'PYEOF'
import re, sys

with open(sys.argv[1], "r", encoding="utf-8") as fh:
    src = fh.read()

# Strip comments AND mask string/template literals (preserving only the exact known pin/import literals)
# so comment text or unrelated string literals cannot satisfy required executable assignments.
token_re = re.compile(r'"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\'|`(?:\\.|[^`\\])*`|/\*[\s\S]*?\*/|//[^\n]*')
kept_literals = {'"1"', "'1'", '"@huggingface/transformers"', "'@huggingface/transformers'"}
def strip_and_mask(m):
    tok = m.group(0)
    if tok[0] in ('"', "'", "`"):
        return tok if tok in kept_literals else '""'
    return ""

code = token_re.sub(strip_and_mask, src)

required = [
    r'env\.allowRemoteModels\s*=\s*false;',
    r'env\.useFSCache\s*=\s*false;',
    r'process\.env\.HF_HUB_DISABLE_TELEMETRY\s*=\s*"1";',
    r'local_files_only\s*:\s*true',
]
for pat in required:
    if not re.search(pat, code):
        print(f"missing {pat}", file=sys.stderr)
        sys.exit(1)

# Telemetry disable MUST execute BEFORE dynamic import("@huggingface/transformers").
tel_idx = code.find('HF_HUB_DISABLE_TELEMETRY = "1"')
imp_idx = code.find('import("@huggingface/transformers")')
if tel_idx == -1 or imp_idx == -1 or tel_idx > imp_idx:
    print("HF_HUB_DISABLE_TELEMETRY must precede import(@huggingface/transformers)", file=sys.stderr)
    sys.exit(1)

# No subsequent override flipping offline pins back on.
if re.search(r'allowRemoteModels\s*=\s*true|useFSCache\s*=\s*true|local_files_only\s*:\s*false', code):
    print("found forbidden online override in embedder.mjs", file=sys.stderr)
    sys.exit(1)
PYEOF
then
  pass "G2-static: embedder.mjs pins offline flags before import with zero overrides"
else
  fail "G2-static: embedder.mjs offline pin order/integrity check failed"
fi

# ── Case 4: Real Node — RT4 bare git repo skip vs plain non-git dir (with spaces) ──
BARE_WS="$SANDBOX/bare-repo.git"
assert_fixture_dir "$BARE_WS"
git init --bare -q "$BARE_WS"
CASES_RUN=$((CASES_RUN + 1))
bare_out=""
bare_rc=0
bare_out=$(node "$CLI" index --workspace "$BARE_WS" --json 2>/dev/null) || bare_rc=$?
if [[ "$bare_rc" -eq 0 && "$bare_out" == *'"skipped":true'* && "$bare_out" == *'"indexed":0'* && ! -e "$BARE_WS/.soleur" ]]; then
  pass "G1-RT4: bare git repo returns skipped:true (exit 0) with uniform schema and creates zero .soleur/"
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

# ── Case 6a: Real Node — fresh git init customer repo (no root .gitignore) ignores .soleur/cache/kb-semantic/index.sqlite ──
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

# ── Case 6b: Real Node — pre-existing .soleur/.gitignore lacking cache/ ignore fails closed ──
UNCOV_WS="$SANDBOX/uncovered-gitignore"
assert_fixture_dir "$UNCOV_WS"
mkdir -p "$UNCOV_WS/.soleur" "$UNCOV_WS/knowledge-base/project/learnings"
printf 'decisions.jsonl\n' > "$UNCOV_WS/.soleur/.gitignore"
printf '# Lesson\nBody\n' > "$UNCOV_WS/knowledge-base/project/learnings/a.md"
CASES_RUN=$((CASES_RUN + 1))
uncov_rc=0
uncov_err=""
uncov_err=$(node "$CLI" index --workspace "$UNCOV_WS" --scope learnings 2>&1 >/dev/null) || uncov_rc=$?
if [[ "$uncov_rc" -ne 0 && "$uncov_err" == *"E_GITIGNORE_UNCOVERED"* ]]; then
  pass "G1-gitignore-eexist: pre-existing .soleur/.gitignore lacking cache/ ignore fails closed"
else
  fail "G1-gitignore-eexist: expected E_GITIGNORE_UNCOVERED, got rc=$uncov_rc err=$uncov_err"
fi

# ── Case 7: Real Node — AT3 ADR-174 + INDEX.md parity against live scripts/generate-kb-index.sh ──
PARITY_WS="$SANDBOX/parity-ws"
assert_fixture_dir "$PARITY_WS"
mkdir -p "$PARITY_WS/knowledge-base/project/learnings/archive" \
         "$PARITY_WS/knowledge-base/project/specs/feat-a/nested/archive" \
         "$PARITY_WS/knowledge-base/engineering/architecture/decisions"
printf '# Index\n' > "$PARITY_WS/knowledge-base/INDEX.md"
printf '# Nested Index\n' > "$PARITY_WS/knowledge-base/project/learnings/INDEX.md"
printf '# Active Learning\nBody\n' > "$PARITY_WS/knowledge-base/project/learnings/active.md"
printf '# Archived Learning\nOld\n' > "$PARITY_WS/knowledge-base/project/learnings/archive/old.md"
printf '# Root Spec Scratch\nTemp\n' > "$PARITY_WS/knowledge-base/project/specs/scratch.md"
printf '# Scratch\nTemp\n' > "$PARITY_WS/knowledge-base/project/specs/feat-a/session-state.md"
printf '# Spec\nReal spec\n' > "$PARITY_WS/knowledge-base/project/specs/feat-a/spec.md"
printf '# Tasks\nReal tasks\n' > "$PARITY_WS/knowledge-base/project/specs/feat-a/tasks.md"
printf '# Design\nNested doc\n' > "$PARITY_WS/knowledge-base/project/specs/feat-a/nested/design.md"
printf '# Nested Archived\nOld\n' > "$PARITY_WS/knowledge-base/project/specs/feat-a/nested/archive/old.md"
printf '# ADR\nDecision\n' > "$PARITY_WS/knowledge-base/engineering/architecture/decisions/ADR-001-test.md"

CASES_RUN=$((CASES_RUN + 1))
expected_oracle="$SANDBOX/oracle-files.txt"
actual_files="$SANDBOX/actual-files.txt"
oracle_out="$SANDBOX/oracle-out"
assert_fixture_dir "$oracle_out"
mkdir -p "$oracle_out"
gen_rc=0
KB_DIR="$PARITY_WS/knowledge-base" bash "$GEN_KB_INDEX" --out "$oracle_out" >/dev/null 2>&1 || gen_rc=$?
grep -oE '\[[^]]+\]\([^)]+\.md\)' "$oracle_out/INDEX.md" \
  | sed -E 's/^\[[^]]+\]\(([^)]+)\)$/knowledge-base\/\1/' \
  | LC_ALL=C sort -u > "$expected_oracle"
node --input-type=module -e '
  import { pathToFileURL } from "node:url";
  const { collectIndexableMarkdownFiles } = await import(pathToFileURL(process.argv[1]).href);
  const files = collectIndexableMarkdownFiles(process.argv[2], "all");
  for (const f of files) console.log(f.relPath);
' "$LIB_DIR/paths.mjs" "$PARITY_WS" > "$actual_files"
if [[ "$gen_rc" -eq 0 && -s "$expected_oracle" ]] && diff -u "$expected_oracle" "$actual_files" >/dev/null 2>&1; then
  pass "G3-AT3: collectIndexableMarkdownFiles matches live generate-kb-index.sh ADR-174 + INDEX.md + nested archive set"
else
  fail "G3-AT3: parity mismatch vs generate-kb-index.sh (gen_rc=$gen_rc)"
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
  const s = openStore({ workspaceRoot: process.argv[2], modelId: "Xenova/all-MiniLM-L6-v2" });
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

# ── Case 9: Real Node — EC3 FTS5 operator-heavy query sanitization under real node:sqlite (own workspace) ──
QUERY_WS="$SANDBOX/query-ws"
assert_fixture_dir "$QUERY_WS"
mkdir -p "$QUERY_WS/knowledge-base/project/learnings"
printf '# Healthy\nReal content after rebuild with Postgres ADR-174 token.\n' > "$QUERY_WS/knowledge-base/project/learnings/healthy.md"
CASES_RUN=$((CASES_RUN + 1))
ec3_out=""
ec3_rc=0
ec3_out=$(node "$CLI" query 'node-sqlite ADR-174: "Postgres" (API_ERROR) NOT OR AND' --workspace "$QUERY_WS" --scope learnings --json 2>/dev/null) || ec3_rc=$?
if [[ "$ec3_rc" -eq 0 ]] && printf '%s' "$ec3_out" | node -e 'const d = JSON.parse(require("fs").readFileSync(0,"utf8")); if (!Array.isArray(d.results) || d.results.length === 0) process.exit(1);'; then
  pass "EC3: FTS5 operator-heavy query produces valid non-empty JSON with zero SQLite syntax error"
else
  fail "EC3: FTS5 operator-heavy query failed rc=$ec3_rc out=$ec3_out"
fi

# ── Case 10a: Real Node — AT4 human mode stdout WARN + lexical result when modelDir is empty ──
EMPTY_MODELS="$SANDBOX/empty-models"
assert_fixture_dir "$EMPTY_MODELS"
mkdir -p "$EMPTY_MODELS"
CASES_RUN=$((CASES_RUN + 1))
human_out=""
human_rc=0
human_out=$(SOLEUR_KB_SEMANTIC_MODEL_DIR="$EMPTY_MODELS" node "$CLI" query "rebuild" --workspace "$QUERY_WS" --scope learnings 2>/dev/null) || human_rc=$?
if [[ "$human_rc" -eq 0 && "$human_out" == *"kb-semantic: WARN"* && "$human_out" == *"healthy.md"* ]]; then
  pass "AT4-human: missing model emits visible stdout WARN and returns lexical hit (exit 0)"
else
  fail "AT4-human: expected exit 0 + stdout WARN + healthy.md, got rc=$human_rc out=$human_out"
fi

# ── Case 10b: Real Node — default unset SOLEUR_KB_SEMANTIC_MODEL_DIR MUST NOT silently claim degraded:false ──
CASES_RUN=$((CASES_RUN + 1))
if [[ ! -d "/usr/local/share/soleur/models" ]]; then
  unset_out=""
  unset_rc=0
  unset_out=$(env -u SOLEUR_KB_SEMANTIC_MODEL_DIR node "$CLI" query "rebuild" --workspace "$QUERY_WS" --scope learnings --json 2>/dev/null) || unset_rc=$?
  if [[ "$unset_rc" -eq 0 ]] && printf '%s' "$unset_out" | node -e '
    const d = JSON.parse(require("fs").readFileSync(0,"utf8"));
    if (d.degraded !== true || d.reason !== "E_OFFLINE_MODEL_MISSING" || !Array.isArray(d.warnings) || d.warnings.length === 0 || d.results.length === 0) process.exit(1);
  '; then
    pass "AT4-unset-default: unset SOLEUR_KB_SEMANTIC_MODEL_DIR reports degraded:true + WARN + lexical hit"
  else
    fail "AT4-unset-default: unset modelDir silently degraded or failed rc=$unset_rc out=$unset_out"
  fi
else
  pass "AT4-unset-default: skipped check (system /usr/local/share/soleur/models exists on host)"
fi

# ── Case 10c: Real Node — --strict-semantic exits non-zero when model weights missing ──
CASES_RUN=$((CASES_RUN + 1))
strict_rc=0
SOLEUR_KB_SEMANTIC_MODEL_DIR="$EMPTY_MODELS" node "$CLI" query "rebuild" --workspace "$QUERY_WS" --scope learnings --strict-semantic >/dev/null 2>&1 || strict_rc=$?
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
tamper_err=$(SOLEUR_KB_SEMANTIC_MODEL_DIR="$TAMPER_MODELS" node "$CLI" query "rebuild" --workspace "$QUERY_WS" --scope learnings 2>&1 >/dev/null) || tamper_rc=$?
if [[ "$tamper_rc" -ne 0 && "$tamper_err" == *"E_WEIGHT_SHA256_MISMATCH"* ]]; then
  pass "G2-EC4: tampered weights fail loud with E_WEIGHT_SHA256_MISMATCH across non-strict mode"
else
  fail "G2-EC4: tampered weights did not fail loud rc=$tamper_rc err=$tamper_err"
fi

# ── Case 12: Mutation check — Guard 1 symlink refusal (using sandbox file, never host /etc) ──
MUT_WS="$SANDBOX/mut-ws"
assert_fixture_dir "$MUT_WS"
mkdir -p "$MUT_WS/knowledge-base/project/learnings"
printf 'outside secret\n' > "$SANDBOX/outside-secret.txt"
printf '# First\nok\n' > "$MUT_WS/knowledge-base/project/learnings/a-first.md"
ln -s "$SANDBOX/outside-secret.txt" "$MUT_WS/knowledge-base/project/learnings/z-second.md"
CASES_RUN=$((CASES_RUN + 1))
sym_rc=0
sym_err=""
sym_err=$(node "$CLI" index --workspace "$MUT_WS" --scope learnings 2>&1 >/dev/null) || sym_rc=$?
if [[ "$sym_rc" -ne 0 && "$sym_err" == *"E_SYMLINK_REFUSED"* ]]; then
  pass "G1-M7: second-member symlink in learnings/ fails loud with E_SYMLINK_REFUSED"
else
  fail "G1-M7: symlink not refused rc=$sym_rc err=$sym_err"
fi

# ── Case 13: Mutation check — Guard 1 knowledge-base/ root refusal ──
CASES_RUN=$((CASES_RUN + 1))
kbroot_rc=0
kbroot_err=""
kbroot_err=$(node "$CLI" index --workspace "$MUT_WS/knowledge-base" --scope learnings 2>&1 >/dev/null) || kbroot_rc=$?
if [[ "$kbroot_rc" -ne 0 && "$kbroot_err" == *"E_INVALID_WORKSPACE_ROOT"* ]]; then
  pass "G1-M2: passing knowledge-base/ as workspaceRoot fails loud with E_INVALID_WORKSPACE_ROOT"
else
  fail "G1-M2: knowledge-base/ root was not refused rc=$kbroot_rc err=$kbroot_err"
fi

# ── Case 14: Mutation check — Guard 3 chunks_fts delete-sync (with pre-delete + survivor controls!) ──
DEL_WS="$SANDBOX/del-ws"
assert_fixture_dir "$DEL_WS"
mkdir -p "$DEL_WS/knowledge-base/project/learnings"
printf '# Keep\nkeep_sentinel_alpha\n' > "$DEL_WS/knowledge-base/project/learnings/keep.md"
printf '# Drop\ndrop_sentinel_omega\n' > "$DEL_WS/knowledge-base/project/learnings/drop.md"
CASES_RUN=$((CASES_RUN + 1))
idx1_rc=0; idx2_rc=0
SOLEUR_KB_SEMANTIC_MODEL_DIR="$EMPTY_MODELS" node "$CLI" index --workspace "$DEL_WS" --scope learnings --json >/dev/null 2>&1 || idx1_rc=$?
before_out=$(SOLEUR_KB_SEMANTIC_MODEL_DIR="$EMPTY_MODELS" node "$CLI" query "drop_sentinel_omega" --workspace "$DEL_WS" --scope learnings --json 2>/dev/null || true)
rm -f "$DEL_WS/knowledge-base/project/learnings/drop.md"
SOLEUR_KB_SEMANTIC_MODEL_DIR="$EMPTY_MODELS" node "$CLI" index --workspace "$DEL_WS" --scope learnings --json >/dev/null 2>&1 || idx2_rc=$?
after_drop=$(SOLEUR_KB_SEMANTIC_MODEL_DIR="$EMPTY_MODELS" node "$CLI" query "drop_sentinel_omega" --workspace "$DEL_WS" --scope learnings --json 2>/dev/null || true)
after_keep=$(SOLEUR_KB_SEMANTIC_MODEL_DIR="$EMPTY_MODELS" node "$CLI" query "keep_sentinel_alpha" --workspace "$DEL_WS" --scope learnings --json 2>/dev/null || true)
if [[ "$idx1_rc" -eq 0 && "$idx2_rc" -eq 0 && "$before_out" == *"drop.md"* && "$after_drop" == *'"results":[]'* && "$after_keep" == *"keep.md"* ]]; then
  pass "G3-M5: deleted doc present before rm, zero ghost hits after rm, survivor intact"
else
  fail "G3-M5: delete-sync failed idx1=$idx1_rc idx2=$idx2_rc before=$before_out after_drop=$after_drop after_keep=$after_keep"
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

# ── Case 16: Stage 1 discoverability probe executes cleanly ──
CASES_RUN=$((CASES_RUN + 1))
probe_out=""
probe_rc=0
probe_out=$(bash "$PROBE_SCRIPT" 2>/dev/null) || probe_rc=$?
if [[ "$probe_rc" -eq 0 && "$probe_out" == kb_semantic_stage1=ok* ]]; then
  pass "G2-probe: scripts/probe-kb-semantic-stage1.sh exits 0 with kb_semantic_stage1=ok"
else
  fail "G2-probe: probe failed rc=$probe_rc out=$probe_out"
fi

echo ""
echo "kb-semantic-guards.test.sh: cases_run=$CASES_RUN passes=$passes fails=$fails ledger=${#FAILED[@]}"

# ADR-193: conservation FIRST, then threshold IMMEDIATELY above floor check (direct printf + exit 1).
if [[ $((passes + fails)) -ne "$CASES_RUN" ]]; then
  printf '[FATAL] accounting: passes+fails (%d) != CASES_RUN (%d)\n' "$((passes + fails))" "$CASES_RUN" >&2
  exit 1
fi
MIN_CASES=19
if [[ "$CASES_RUN" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: only %d case(s) ran, floor is %d\n' "$CASES_RUN" "$MIN_CASES" >&2
  exit 1
fi
[[ "$fails" -eq 0 ]] || exit 1
