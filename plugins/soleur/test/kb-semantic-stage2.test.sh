#!/usr/bin/env bash
# kb-semantic-stage2.test.sh — Guards 2 & 3 for Stage 2 kb-semantic (#13310, ADR-337).
# Exercises kb-semantic-recall.sh (passive/explicit/tamper/closed-allowlist/watchdog),
# hydrate-kb-semantic-deps.sh (staging/.npmrc/env-scrub/lockdir/rollback/recovery/symlinks/--check),
# and structural lifecycle recall wiring across brainstorm/plan/work/review/learnings-researcher.
# Zero network, zero real npm registry calls, fully isolated HOME/XDG/SOLEUR_KB_SEMANTIC_* env.
export TMPDIR="${TMPDIR:-/var/tmp}"

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Register EXIT/signal cleanup BEFORE sourcing test-helpers.sh (ADR-129).
SANDBOX=""
# shellcheck disable=SC2329
cleanup() {
  [[ -n "${SANDBOX:-}" ]] || return 0
  assert_fixture_dir "$SANDBOX"
  rm -rf "$SANDBOX"
  return 0
}
trap cleanup EXIT
trap 'cleanup; trap - INT; kill -INT $$' INT
trap 'cleanup; trap - TERM; kill -TERM $$' TERM
trap 'cleanup; trap - HUP; kill -HUP $$' HUP

# shellcheck disable=SC1091
source "$SCRIPT_DIR/test-helpers.sh"
set +e

SANDBOX="$(mktemp -d -t kb-sem-s2.XXXXXXXX)" || {
  printf '[FATAL] mktemp failed\n' >&2
  exit 2
}
assert_fixture_dir "$SANDBOX"

REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
RECALL_SH="$REPO_ROOT/plugins/soleur/skills/kb-search/scripts/kb-semantic-recall.sh"
HYDRATE_SH="$REPO_ROOT/plugins/soleur/skills/kb-search/scripts/hydrate-kb-semantic-deps.sh"
REAL_PLUGIN_ROOT="$REPO_ROOT/plugins/soleur"

# Hermetic environment isolation.
ISO_HOME="$SANDBOX/iso-home"
ISO_XDG="$SANDBOX/iso-xdg"
ISO_SYS_MODELS="$SANDBOX/iso-sys-models"
mkdir -p "$ISO_HOME" "$ISO_XDG"
export HOME="$ISO_HOME"
export XDG_DATA_HOME="$ISO_XDG"
export SOLEUR_KB_SEMANTIC_SYSTEM_MODEL_DIR="$ISO_SYS_MODELS"
unset SOLEUR_KB_SEMANTIC_MODEL_DIR
unset SOLEUR_KB_SEMANTIC_INSTALL_DIR
unset SOLEUR_KB_SEMANTIC_DEBUG
unset SOLEUR_KB_SEMANTIC_TIMEOUT_SECS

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
  printf '[FATAL] kb-semantic-stage2: instrument self-test failed\n' >&2
  exit 1
fi
passes=0; fails=0; FAILED=(); CASES_RUN=0

echo "=== kb-semantic Stage 2 Guards 2 & 3 (#13310) ==="

# Shared fixture workspace (all fixture KB strings rooted under $FIXTURE_WS/knowledge-base/...).
FIXTURE_WS="$SANDBOX/fixture-ws"
mkdir -p "$FIXTURE_WS/knowledge-base/project/learnings" "$FIXTURE_WS/knowledge-base/engineering/architecture/decisions"
printf '# SQLite Cache Guide\nWAL and FTS5 cache isolation notes.\n' > "$FIXTURE_WS/knowledge-base/project/learnings/sqlite-cache.md"
printf '# ADR-999 Local Retrieval\nDecision on local hybrid retrieval.\n' > "$FIXTURE_WS/knowledge-base/engineering/architecture/decisions/ADR-999.md"

# ── Case 1: Passive hosted ENOENT (absent kb-semantic-cli.mjs) -> exit 0, empty stdout/stderr, zero .soleur/ ──
HOSTED_PLUGIN="$SANDBOX/hosted-plugin"
mkdir -p "$HOSTED_PLUGIN/skills/kb-search/scripts"
CASES_RUN=$((CASES_RUN + 1))
out="" err="" rc=0
out="$(bash "$RECALL_SH" --plugin-root "$HOSTED_PLUGIN" --workspace "$FIXTURE_WS" --scope adrs -- "local retrieval" 2>"$SANDBOX/c1.err")" || rc=$?
err="$(cat "$SANDBOX/c1.err")"
if [[ "$rc" -eq 0 && -z "$out" && -z "$err" && ! -e "$FIXTURE_WS/.soleur" ]]; then
  pass "G2-hosted-enoent: passive missing CLI exits 0 with empty stdout/stderr and zero .soleur/"
else
  fail "G2-hosted-enoent: unexpected rc=$rc out=[$out] err=[$err] soleur=$(test -e "$FIXTURE_WS/.soleur" && echo yes || echo no)"
fi

# ── Case 2: Passive unconfigured workstation (real CLI present, no weights) -> exit 0, empty stdout/stderr, zero .soleur/ ──
CASES_RUN=$((CASES_RUN + 1))
out="" err="" rc=0
out="$(bash "$RECALL_SH" --plugin-root "$REAL_PLUGIN_ROOT" --workspace "$FIXTURE_WS" --scope learnings -- "sqlite cache" 2>"$SANDBOX/c2.err")" || rc=$?
err="$(cat "$SANDBOX/c2.err")"
if [[ "$rc" -eq 0 && -z "$out" && -z "$err" && ! -e "$FIXTURE_WS/.soleur" ]]; then
  pass "G2-unconfigured: passive missing weights exits 0 with empty stdout/stderr and zero .soleur/"
else
  fail "G2-unconfigured: unexpected rc=$rc out=[$out] err=[$err]"
fi

# ── Case 3: Passive empty query -> exit 0, empty stdout/stderr, zero .soleur/ ──
CASES_RUN=$((CASES_RUN + 1))
out="" err="" rc=0
out="$(bash "$RECALL_SH" --plugin-root "$REAL_PLUGIN_ROOT" --workspace "$FIXTURE_WS" --scope learnings -- "   " 2>"$SANDBOX/c3.err")" || rc=$?
err="$(cat "$SANDBOX/c3.err")"
if [[ "$rc" -eq 0 && -z "$out" && -z "$err" && ! -e "$FIXTURE_WS/.soleur" ]]; then
  pass "G2-empty-query: passive whitespace query short-circuits silently"
else
  fail "G2-empty-query: unexpected rc=$rc out=[$out] err=[$err]"
fi

# ── Case 4: Passive unsupported Node (< 22.13 stub) -> exit 0, empty stdout/stderr ──
OLD_NODE_BIN="$SANDBOX/old-node-bin"
OLD_MODELS="$SANDBOX/old-node-models"
mkdir -p "$OLD_NODE_BIN" "$OLD_MODELS/Xenova/all-MiniLM-L6-v2"
cat > "$OLD_NODE_BIN/node" <<'SH'
#!/usr/bin/env bash
if [[ "${1:-}" == "--version" ]]; then echo "v20.11.0"; exit 0; fi
exit 99
SH
chmod 0755 "$OLD_NODE_BIN/node"
CASES_RUN=$((CASES_RUN + 1))
out="" err="" rc=0
out="$(PATH="$OLD_NODE_BIN:/usr/bin:/bin" bash "$RECALL_SH" --plugin-root "$REAL_PLUGIN_ROOT" --workspace "$FIXTURE_WS" --model-dir "$OLD_MODELS" --scope learnings -- "sqlite" 2>"$SANDBOX/c4.err")" || rc=$?
err="$(cat "$SANDBOX/c4.err")"
if [[ "$rc" -eq 0 && -z "$out" && -z "$err" && ! -e "$FIXTURE_WS/.soleur" ]]; then
  pass "G2-old-node: passive Node < 22.13 exits 0 with empty stdout/stderr"
else
  fail "G2-old-node: unexpected rc=$rc out=[$out] err=[$err]"
fi

# ── Case 5: Passive unwritable workspace -> exit 0, empty stdout/stderr ──
RO_FIXTURE_WS="$SANDBOX/ro-ws"
mkdir -p "$RO_FIXTURE_WS/knowledge-base/project/learnings"
chmod 0555 "$RO_FIXTURE_WS"
CASES_RUN=$((CASES_RUN + 1))
out="" err="" rc=0
out="$(bash "$RECALL_SH" --plugin-root "$REAL_PLUGIN_ROOT" --workspace "$RO_FIXTURE_WS" --scope learnings -- "sqlite" 2>"$SANDBOX/c5.err")" || rc=$?
err="$(cat "$SANDBOX/c5.err")"
chmod 0755 "$RO_FIXTURE_WS"
if [[ "$rc" -eq 0 && -z "$out" && -z "$err" ]]; then
  pass "G2-ro-workspace: passive unwritable workspace exits 0 silently"
else
  fail "G2-ro-workspace: unexpected rc=$rc out=[$out] err=[$err]"
fi

# ── Case 6: Passive dangling symlink at model dir -> FAIL LOUD E_SYMLINK_REFUSED ──
DANGLE_MODELS="$SANDBOX/dangle-models"
mkdir -p "$DANGLE_MODELS/Xenova"
ln -s "$SANDBOX/does-not-exist" "$DANGLE_MODELS/Xenova/all-MiniLM-L6-v2"
CASES_RUN=$((CASES_RUN + 1))
out="" err="" rc=0
out="$(bash "$RECALL_SH" --plugin-root "$REAL_PLUGIN_ROOT" --workspace "$FIXTURE_WS" --model-dir "$DANGLE_MODELS" --scope learnings -- "sqlite" 2>"$SANDBOX/c6.err")" || rc=$?
err="$(cat "$SANDBOX/c6.err")"
if [[ "$rc" -ne 0 && "$err" == *"E_SYMLINK_REFUSED"* ]]; then
  pass "G2-dangling-symlink: passive dangling model symlink fails loud with E_SYMLINK_REFUSED"
else
  fail "G2-dangling-symlink: expected fail-loud E_SYMLINK_REFUSED, got rc=$rc err=[$err]"
fi

# ── Case 7: Passive symlinked knowledge-base/ -> FAIL LOUD E_SYMLINK_REFUSED ──
SYMLINK_WS="$SANDBOX/symlink-ws"
mkdir -p "$SYMLINK_WS"
ln -s "$FIXTURE_WS/knowledge-base" "$SYMLINK_WS/knowledge-base"
CASES_RUN=$((CASES_RUN + 1))
out="" err="" rc=0
out="$(bash "$RECALL_SH" --plugin-root "$REAL_PLUGIN_ROOT" --workspace "$SYMLINK_WS" --scope learnings -- "sqlite" 2>"$SANDBOX/c7.err")" || rc=$?
err="$(cat "$SANDBOX/c7.err")"
if [[ "$rc" -ne 0 && "$err" == *"E_SYMLINK_REFUSED"* ]]; then
  pass "G2-symlink-kb: passive symlinked knowledge-base fails loud with E_SYMLINK_REFUSED"
else
  fail "G2-symlink-kb: expected fail-loud E_SYMLINK_REFUSED, got rc=$rc err=[$err]"
fi

# ── Case 8: Passive tampered weight file with NO hydrated node_modules -> verify-weights FAILS LOUD, zero .soleur/ ──
TAMPER_MODELS="$SANDBOX/tamper-models"
mkdir -p "$TAMPER_MODELS/Xenova/all-MiniLM-L6-v2/onnx"
printf 'tampered-bytes' > "$TAMPER_MODELS/Xenova/all-MiniLM-L6-v2/onnx/model_quantized.onnx"
printf '{"tampered":true}' > "$TAMPER_MODELS/Xenova/all-MiniLM-L6-v2/config.json"
printf '{}' > "$TAMPER_MODELS/Xenova/all-MiniLM-L6-v2/tokenizer.json"
printf '{}' > "$TAMPER_MODELS/Xenova/all-MiniLM-L6-v2/tokenizer_config.json"
printf '{}' > "$TAMPER_MODELS/Xenova/all-MiniLM-L6-v2/special_tokens_map.json"
CASES_RUN=$((CASES_RUN + 1))
out="" err="" rc=0
out="$(bash "$RECALL_SH" --plugin-root "$REAL_PLUGIN_ROOT" --workspace "$FIXTURE_WS" --model-dir "$TAMPER_MODELS" --scope learnings -- "sqlite" 2>"$SANDBOX/c8.err")" || rc=$?
err="$(cat "$SANDBOX/c8.err")"
if [[ "$rc" -ne 0 && "$err" == *"E_WEIGHT_SHA256_MISMATCH"* && ! -e "$FIXTURE_WS/.soleur" ]]; then
  pass "G2-tamper-no-deps: passive tampered weights fail loud with E_WEIGHT_SHA256_MISMATCH and zero .soleur/"
else
  fail "G2-tamper-no-deps: expected E_WEIGHT_SHA256_MISMATCH without .soleur/, got rc=$rc err=[$err]"
fi

# Build a stub plugin root with a programmable kb-semantic-cli.mjs for Cases 9–13.
STUB_PLUGIN="$SANDBOX/stub-plugin"
STUB_MODELS="$SANDBOX/stub-models"
mkdir -p "$STUB_PLUGIN/lib/kb-semantic/node_modules/@huggingface/transformers" "$STUB_MODELS/Xenova/all-MiniLM-L6-v2"
printf '{"name":"@huggingface/transformers"}\n' > "$STUB_PLUGIN/lib/kb-semantic/node_modules/@huggingface/transformers/package.json"
printf '{"lockfileVersion":3}\n' > "$STUB_PLUGIN/lib/kb-semantic/package-lock.json"
cat > "$STUB_PLUGIN/lib/kb-semantic-cli.mjs" <<'EOF'
const mode = process.env.STUB_CLI_MODE || "ok";
const args = process.argv.slice(2);
if (mode === "verify-ok" && args[0] === "verify-weights") {
  process.stdout.write("ok Xenova/all-MiniLM-L6-v2 (5 files, 100 bytes)\n");
  process.exit(0);
}
if (mode === "ok") {
  if (!args.includes("--no-embed-sync")) {
    process.stderr.write("kb-semantic-cli: E_TEST_MISSING_NO_EMBED_SYNC\n");
    process.exit(1);
  }
  process.stdout.write("kb-semantic: WARN — oversized skipped\n");
  process.stdout.write("skipped (bare_repo)\n");
  const fixtureRel = "knowledge-base/project/learnings/sqlite-cache.md";
  process.stdout.write(`${fixtureRel}\t0.032000\tSQLite Cache Guide\n`);
  process.exit(0);
}
if (mode === "busy") {
  process.stderr.write("kb-semantic-cli: E_SQLITE_BUSY: locked\n");
  process.exit(1);
}
if (mode === "readonly") {
  process.stderr.write("kb-semantic-cli: E_READONLY_WORKSPACE: read-only\n");
  process.exit(1);
}
if (mode === "corrupt") {
  process.stderr.write("kb-semantic-cli: E_INTERNAL: SQLITE_CORRUPT database disk image is malformed\n");
  process.exit(1);
}
if (mode === "unknown") {
  process.stderr.write("kb-semantic-cli: E_BOGUS_FAULT: unexpected failure\n");
  process.exit(1);
}
if (mode === "hang") {
  setTimeout(() => {}, 30000);
}
EOF

# ── Case 9: Passive valid weights without deps -> verify-weights exits 0 -> silent empty exit 0 ──
STUB_PLUGIN_NODEPS="$SANDBOX/stub-plugin-nodeps"
mkdir -p "$STUB_PLUGIN_NODEPS/lib/kb-semantic"
cp "$STUB_PLUGIN/lib/kb-semantic-cli.mjs" "$STUB_PLUGIN_NODEPS/lib/kb-semantic-cli.mjs"
cp "$STUB_PLUGIN/lib/kb-semantic/package-lock.json" "$STUB_PLUGIN_NODEPS/lib/kb-semantic/package-lock.json"
CASES_RUN=$((CASES_RUN + 1))
out="" err="" rc=0
out="$(STUB_CLI_MODE=verify-ok bash "$RECALL_SH" --plugin-root "$STUB_PLUGIN_NODEPS" --workspace "$FIXTURE_WS" --model-dir "$STUB_MODELS" --scope learnings -- "sqlite" 2>"$SANDBOX/c9.err")" || rc=$?
err="$(cat "$SANDBOX/c9.err")"
if [[ "$rc" -eq 0 && -z "$out" && -z "$err" && ! -e "$FIXTURE_WS/.soleur" ]]; then
  pass "G2-valid-weights-no-deps: passive verify-weights ok without deps exits 0 silently with zero .soleur/"
else
  fail "G2-valid-weights-no-deps: unexpected rc=$rc out=[$out] err=[$err]"
fi

# ── Case 10: Passive --no-embed-sync output filter strips WARN/skipped and keeps <path>\t<title> ──
CASES_RUN=$((CASES_RUN + 1))
out="" err="" rc=0
out="$(STUB_CLI_MODE=ok bash "$RECALL_SH" --plugin-root "$STUB_PLUGIN" --workspace "$FIXTURE_WS" --model-dir "$STUB_MODELS" --scope learnings -- "sqlite" 2>"$SANDBOX/c10.err")" || rc=$?
err="$(cat "$SANDBOX/c10.err")"
fixture_expected_row="$(printf 'knowledge-base/project/learnings/sqlite-cache.md\tSQLite Cache Guide')"
if [[ "$rc" -eq 0 && "$out" == "$fixture_expected_row" && -z "$err" ]]; then
  pass "G2-passive-filter: --no-embed-sync passed and stdout filtered to compact <path>\\t<title>"
else
  fail "G2-passive-filter: unexpected rc=$rc out=[$out] err=[$err]"
fi

# ── Case 11: Closed passive allowlist (E_SQLITE_BUSY/E_READONLY_WORKSPACE silent; SQLITE_CORRUPT/unknown fail-loud) ──
CASES_RUN=$((CASES_RUN + 1))
c11_ok=1
for allow_mode in busy readonly; do
  out="" rc=0
  out="$(STUB_CLI_MODE="$allow_mode" bash "$RECALL_SH" --plugin-root "$STUB_PLUGIN" --workspace "$FIXTURE_WS" --model-dir "$STUB_MODELS" --scope learnings -- "sqlite" 2>"$SANDBOX/c11-$allow_mode.err")" || rc=$?
  if [[ "$rc" -ne 0 || -n "$out" || -s "$SANDBOX/c11-$allow_mode.err" ]]; then
    c11_ok=0
  fi
done
for loud_mode in corrupt unknown; do
  rc=0
  STUB_CLI_MODE="$loud_mode" bash "$RECALL_SH" --plugin-root "$STUB_PLUGIN" --workspace "$FIXTURE_WS" --model-dir "$STUB_MODELS" --scope learnings -- "sqlite" >"$SANDBOX/c11-$loud_mode.out" 2>"$SANDBOX/c11-$loud_mode.err" || rc=$?
  if [[ "$rc" -eq 0 || ! -s "$SANDBOX/c11-$loud_mode.err" ]]; then
    c11_ok=0
  fi
done
if [[ "$c11_ok" -eq 1 ]]; then
  pass "G2-closed-allowlist: E_SQLITE_BUSY/E_READONLY_WORKSPACE degrade silently; SQLITE_CORRUPT/unknown fail loud"
else
  fail "G2-closed-allowlist: allowlist/fail-loud discrimination failed"
fi

# ── Case 12: Watchdog SOLEUR_KB_SEMANTIC_TIMEOUT_SECS=1 under timeout AND fork-and-kill Perl fallback ──
CASES_RUN=$((CASES_RUN + 1))
out_t="" err_t="" rc_t=0
out_t="$(SOLEUR_KB_SEMANTIC_TIMEOUT_SECS=1 STUB_CLI_MODE=hang bash "$RECALL_SH" --plugin-root "$STUB_PLUGIN" --workspace "$FIXTURE_WS" --model-dir "$STUB_MODELS" --scope learnings -- "sqlite" 2>"$SANDBOX/c12-t.err")" || rc_t=$?
err_t="$(cat "$SANDBOX/c12-t.err")"

# Construct a PATH containing node + core tools but NO timeout/gtimeout to force /usr/bin/perl watchdog.
NO_TO_BIN="$SANDBOX/no-timeout-bin"
mkdir -p "$NO_TO_BIN"
for tool in bash dirname node awk grep cat rm mkdir mktemp date sha256sum shasum tr; do
  tool_path="$(command -v "$tool" 2>/dev/null || true)"
  if [[ -n "$tool_path" ]]; then
    ln -sf "$tool_path" "$NO_TO_BIN/$tool"
  fi
done
out_p="" err_p="" rc_p=0
out_p="$(PATH="$NO_TO_BIN" SOLEUR_KB_SEMANTIC_TIMEOUT_SECS=1 STUB_CLI_MODE=hang bash "$RECALL_SH" --plugin-root "$STUB_PLUGIN" --workspace "$FIXTURE_WS" --model-dir "$STUB_MODELS" --scope learnings -- "sqlite" 2>"$SANDBOX/c12-p.err")" || rc_p=$?
err_p="$(cat "$SANDBOX/c12-p.err")"

if [[ "$rc_t" -eq 0 && -z "$out_t" && -z "$err_t" && "$rc_p" -eq 0 && -z "$out_p" && -z "$err_p" ]]; then
  pass "G2-watchdog: 1s timeout degrades silently under both timeout and fork-and-kill Perl watchdog with zero Alarm clock stderr"
else
  fail "G2-watchdog: timeout(rc=$rc_t out=[$out_t] err=[$err_t]) perl(rc=$rc_p out=[$out_p] err=[$err_p])"
fi

# ── Case 13: Leading-dash query + shell metacharacters + SOLEUR_KB_SEMANTIC_DEBUG=1 never leaks query or HOME ──
CASES_RUN=$((CASES_RUN + 1))
# shellcheck disable=SC2016
SECRET_Q='--ignore-scripts $(id) "SECRET_QUERY_SENTINEL_42"'
out="" err="" rc=0
out="$(SOLEUR_KB_SEMANTIC_DEBUG=1 STUB_CLI_MODE=ok bash "$RECALL_SH" --plugin-root "$STUB_PLUGIN" --workspace "$FIXTURE_WS" --model-dir "$STUB_MODELS" --scope learnings -- "$SECRET_Q" 2>"$SANDBOX/c13.err")" || rc=$?
err="$(cat "$SANDBOX/c13.err")"
if [[ "$rc" -eq 0 && "$err" == *"kb-semantic-debug: mode=passive"* && "$err" != *"SECRET_QUERY_SENTINEL_42"* && "$err" != *"$ISO_HOME"* ]]; then
  pass "G2-debug-trace: leading-dash/metachar query safe and SOLEUR_KB_SEMANTIC_DEBUG=1 emits closed-enum trace without query/HOME"
else
  fail "G2-debug-trace: rc=$rc err=[$err]"
fi

# ── Case 14: --explicit hosted ENOENT -> exit 0, clean WARN, ZERO local setup commands ──
CASES_RUN=$((CASES_RUN + 1))
out="" err="" rc=0
out="$(bash "$RECALL_SH" --explicit --plugin-root "$HOSTED_PLUGIN" --workspace "$FIXTURE_WS" --scope learnings -- "sqlite cache" 2>"$SANDBOX/c14.err")" || rc=$?
err="$(cat "$SANDBOX/c14.err")"
if [[ "$rc" -eq 0 && "$out" == *"kb-semantic: WARN — semantic index unavailable (ENOENT)"* && "$out" != *"hydrate-kb-semantic-deps.sh"* && -z "$err" ]]; then
  pass "G2-explicit-enoent: --explicit hosted ENOENT emits clean WARN with zero local setup commands"
else
  fail "G2-explicit-enoent: rc=$rc out=[$out] err=[$err]"
fi

# ── Case 15: --explicit unsupported Node -> exit 0, E_NODE_UNSUPPORTED WARN ──
CASES_RUN=$((CASES_RUN + 1))
out="" err="" rc=0
out="$(PATH="$OLD_NODE_BIN:/usr/bin:/bin" bash "$RECALL_SH" --explicit --plugin-root "$REAL_PLUGIN_ROOT" --workspace "$FIXTURE_WS" --scope learnings -- "sqlite cache" 2>"$SANDBOX/c15.err")" || rc=$?
if [[ "$rc" -eq 0 && "$out" == *"E_NODE_UNSUPPORTED"* ]]; then
  pass "G2-explicit-old-node: --explicit Node < 22.13 emits clean E_NODE_UNSUPPORTED WARN"
else
  fail "G2-explicit-old-node: rc=$rc out=[$out]"
fi

# ── Case 16: --explicit local missing weights/deps -> ONE deduped WARN + ordered remediation + lexical hit ──
EXP_FIXTURE_WS="$SANDBOX/explicit-ws"
mkdir -p "$EXP_FIXTURE_WS/knowledge-base/project/learnings"
printf '# SQLite Cache Isolation\nWAL and FTS5 cache isolation notes.\n' > "$EXP_FIXTURE_WS/knowledge-base/project/learnings/sqlite-cache.md"
CASES_RUN=$((CASES_RUN + 1))
out="" rc=0
out="$(bash "$RECALL_SH" --explicit --plugin-root "$REAL_PLUGIN_ROOT" --workspace "$EXP_FIXTURE_WS" --scope learnings -- "SQLite Cache" 2>"$SANDBOX/c16.err")" || rc=$?
warn_cnt="$(printf '%s\n' "$out" | grep -c '^kb-semantic: WARN' || true)"
if [[ "$rc" -eq 0 && "$warn_cnt" -eq 1 && "$out" == *"hydrate-kb-semantic-deps.sh"* && "$out" == *"--download-weights"* && "$out" == *"--index"* && "$out" == *"sqlite-cache.md"* ]]; then
  pass "G2-explicit-remediation: --explicit emits 1 deduped WARN + ordered remediation + lexical FTS5 hit"
else
  fail "G2-explicit-remediation: rc=$rc warn_cnt=$warn_cnt out=[$out]"
fi

# ── Cases 17–21: hydrate-kb-semantic-deps.sh (Guard 3) ──
HYD_PLUGIN="$SANDBOX/hyd-plugin"
mkdir -p "$HYD_PLUGIN/lib/kb-semantic"
printf '{"name":"kb-semantic","private":true}\n' > "$HYD_PLUGIN/lib/kb-semantic/package.json"
printf '{"lockfileVersion":3,"packages":{"v":1}}\n' > "$HYD_PLUGIN/lib/kb-semantic/package-lock.json"
printf 'ignore-scripts=true\nmin-release-age=3\n' > "$HYD_PLUGIN/lib/kb-semantic/.npmrc"

STUB_NPM_BIN="$SANDBOX/stub-npm-bin"
mkdir -p "$STUB_NPM_BIN"
cat > "$STUB_NPM_BIN/npm" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${STUB_NPM_ENV_OUT:-}" != "" ]]; then
  env | sort > "$STUB_NPM_ENV_OUT"
fi
if [[ "${STUB_NPM_STAGE_CHECK:-}" != "" ]]; then
  test -f ".npmrc" && test -f "package.json" && test -f "package-lock.json" && printf 'stage_ok\n' > "$STUB_NPM_STAGE_CHECK"
fi
if [[ "${STUB_NPM_FAIL:-0}" == "1" ]]; then
  echo "simulated npm ci failure" >&2
  exit 1
fi
mkdir -p node_modules/@huggingface/transformers
printf '{"name":"@huggingface/transformers","version":"%s"}\n' "${STUB_NPM_VER:-1.0.0}" > node_modules/@huggingface/transformers/package.json
SH
chmod 0755 "$STUB_NPM_BIN/npm"

# ── Case 17: Hydration creates ONLY node_modules + .soleur-package-lock.sha256, scrubs env, passes --check & detects drift ──
HYD_INST="$SANDBOX/hyd-install-1"
ENV_CAP="$SANDBOX/npm-env.txt"
STAGE_CAP="$SANDBOX/npm-stage.txt"
CASES_RUN=$((CASES_RUN + 1))
rc=0
PATH="$STUB_NPM_BIN:$PATH" \
  SOLEUR_KB_SEMANTIC_INSTALL_DIR="$HYD_INST" \
  STUB_NPM_ENV_OUT="$ENV_CAP" \
  STUB_NPM_STAGE_CHECK="$STAGE_CAP" \
  NPM_TOKEN="leak-token" \
  NODE_AUTH_TOKEN="leak-auth" \
  npm_config_registry="https://evil.invalid" \
  NPM_CONFIG_IGNORE_SCRIPTS="false" \
  NODE_OPTIONS="--require=/evil.js" \
  bash "$HYDRATE_SH" --plugin-root "$HYD_PLUGIN" >"$SANDBOX/c17.out" 2>"$SANDBOX/c17.err" || rc=$?

check_ok_rc=0
SOLEUR_KB_SEMANTIC_INSTALL_DIR="$HYD_INST" bash "$HYDRATE_SH" --check --plugin-root "$HYD_PLUGIN" || check_ok_rc=$?

# Mutate lockfile copy to verify --check detects drift with exit 1.
HYD_PLUGIN_V2="$SANDBOX/hyd-plugin-v2"
mkdir -p "$HYD_PLUGIN_V2/lib/kb-semantic"
cp "$HYD_PLUGIN/lib/kb-semantic/package.json" "$HYD_PLUGIN/lib/kb-semantic/.npmrc" "$HYD_PLUGIN_V2/lib/kb-semantic/"
printf '{"lockfileVersion":3,"packages":{"v":2}}\n' > "$HYD_PLUGIN_V2/lib/kb-semantic/package-lock.json"
check_drift_rc=0
SOLEUR_KB_SEMANTIC_INSTALL_DIR="$HYD_INST" bash "$HYDRATE_SH" --check --plugin-root "$HYD_PLUGIN_V2" || check_drift_rc=$?

mjs_count="$(find "$HYD_INST" -maxdepth 2 -name '*.mjs' | wc -l | tr -d ' ')"
if [[ "$rc" -eq 0 && "$check_ok_rc" -eq 0 && "$check_drift_rc" -eq 1 && "$mjs_count" -eq 0 \
  && ! -e "$HYD_INST/.npmrc" \
  && -f "$HYD_INST/.soleur-package-lock.sha256" \
  && -f "$STAGE_CAP" \
  && "$(grep -c '^NPM_CONFIG_USERCONFIG=/dev/null$' "$ENV_CAP" || true)" -eq 1 \
  && "$(grep -c '^NPM_CONFIG_GLOBALCONFIG=/dev/null$' "$ENV_CAP" || true)" -eq 1 \
  && "$(grep -c '^NPM_CONFIG_IGNORE_SCRIPTS=true$' "$ENV_CAP" || true)" -eq 1 ]] \
  && ! grep -qiE '^(npm_token|node_auth_token|node_options|npm_config_registry)=' "$ENV_CAP"; then
  pass "G3-hydrate-clean: hydrates ONLY node_modules+stamp, stages .npmrc, scrubs env, --check=0 and drift=1"
else
  fail "G3-hydrate-clean: rc=$rc check_ok=$check_ok_rc check_drift=$check_drift_rc mjs=$mjs_count"
fi

# ── Case 18: Rollback on failing npm ci (exit 3) preserves V1 node_modules AND V1 stamp ──
CASES_RUN=$((CASES_RUN + 1))
v1_stamp="$(cat "$HYD_INST/.soleur-package-lock.sha256")"
fail_rc=0
PATH="$STUB_NPM_BIN:$PATH" \
  SOLEUR_KB_SEMANTIC_INSTALL_DIR="$HYD_INST" \
  STUB_NPM_FAIL=1 \
  bash "$HYDRATE_SH" --plugin-root "$HYD_PLUGIN_V2" >"$SANDBOX/c18.out" 2>"$SANDBOX/c18.err" || fail_rc=$?
after_stamp="$(cat "$HYD_INST/.soleur-package-lock.sha256" 2>/dev/null || true)"
after_ver="$(cat "$HYD_INST/node_modules/@huggingface/transformers/package.json" 2>/dev/null || true)"
if [[ "$fail_rc" -eq 3 && "$after_stamp" == "$v1_stamp" && "$after_ver" == *'"1.0.0"'* ]]; then
  pass "G3-hydrate-rollback: failing npm ci exits 3 and leaves prior V1 node_modules + stamp intact"
else
  fail "G3-hydrate-rollback: fail_rc=$fail_rc stamp_match=$(test "$after_stamp" = "$v1_stamp" && echo yes || echo no)"
fi

# ── Case 19: Interrupted-swap recovery (both half-states: missing node_modules + orphan .node_modules.old) ──
HYD_REC1="$SANDBOX/hyd-rec1"
mkdir -p "$HYD_REC1/.node_modules.old/@huggingface/transformers"
printf '{"name":"@huggingface/transformers","version":"0.9.0"}\n' > "$HYD_REC1/.node_modules.old/@huggingface/transformers/package.json"
printf '%s\n' "$v1_stamp" > "$HYD_REC1/.soleur-package-lock.sha256.old"
CASES_RUN=$((CASES_RUN + 1))
rec1_rc=0
PATH="$STUB_NPM_BIN:$PATH" \
  SOLEUR_KB_SEMANTIC_INSTALL_DIR="$HYD_REC1" \
  STUB_NPM_FAIL=1 \
  bash "$HYDRATE_SH" --plugin-root "$HYD_PLUGIN_V2" >"$SANDBOX/c19a.out" 2>"$SANDBOX/c19a.err" || rec1_rc=$?

HYD_REC2="$SANDBOX/hyd-rec2"
mkdir -p "$HYD_REC2/node_modules/@huggingface/transformers" "$HYD_REC2/.node_modules.old"
printf '{"name":"@huggingface/transformers","version":"1.0.0"}\n' > "$HYD_REC2/node_modules/@huggingface/transformers/package.json"
printf '%s\n' "$v1_stamp" > "$HYD_REC2/.soleur-package-lock.sha256"
rec2_rc=0
PATH="$STUB_NPM_BIN:$PATH" \
  SOLEUR_KB_SEMANTIC_INSTALL_DIR="$HYD_REC2" \
  bash "$HYDRATE_SH" --plugin-root "$HYD_PLUGIN" >"$SANDBOX/c19b.out" 2>"$SANDBOX/c19b.err" || rec2_rc=$?

if [[ "$rec1_rc" -eq 3 && -f "$HYD_REC1/node_modules/@huggingface/transformers/package.json" && -f "$HYD_REC1/.soleur-package-lock.sha256" \
  && "$rec2_rc" -eq 0 && ! -e "$HYD_REC2/.node_modules.old" ]]; then
  pass "G3-hydrate-recovery: both interrupted-swap half-states recovered cleanly"
else
  fail "G3-hydrate-recovery: rec1_rc=$rec1_rc rec2_rc=$rec2_rc"
fi

# ── Case 20: Symlink refusal on $INSTALL_DIR -> exit 2 ──
HYD_REAL="$SANDBOX/hyd-real-dir"
HYD_LINK="$SANDBOX/hyd-link-dir"
mkdir -p "$HYD_REAL"
ln -s "$HYD_REAL" "$HYD_LINK"
CASES_RUN=$((CASES_RUN + 1))
sym_rc=0
SOLEUR_KB_SEMANTIC_INSTALL_DIR="$HYD_LINK" bash "$HYDRATE_SH" --plugin-root "$HYD_PLUGIN" >"$SANDBOX/c20.out" 2>"$SANDBOX/c20.err" || sym_rc=$?
if [[ "$sym_rc" -eq 2 && "$(cat "$SANDBOX/c20.err")" == *"E_SYMLINK_REFUSED"* ]]; then
  pass "G3-hydrate-symlink: symlinked INSTALL_DIR refused with exit 2 and E_SYMLINK_REFUSED"
else
  fail "G3-hydrate-symlink: expected exit 2 E_SYMLINK_REFUSED, got sym_rc=$sym_rc"
fi

# ── Case 21: Lockdir contention (live $$ refuses with exit 2) and stale lock (dead subshell PID reclaimed) ──
HYD_LOCK_WS="$SANDBOX/hyd-lock-ws"
mkdir -p "$HYD_LOCK_WS/.hydrate.lock.d"
printf '%s\n' "$$" > "$HYD_LOCK_WS/.hydrate.lock.d/pid"
CASES_RUN=$((CASES_RUN + 1))
live_rc=0
PATH="$STUB_NPM_BIN:$PATH" SOLEUR_KB_SEMANTIC_INSTALL_DIR="$HYD_LOCK_WS" bash "$HYDRATE_SH" --plugin-root "$HYD_PLUGIN" >"$SANDBOX/c21a.out" 2>"$SANDBOX/c21a.err" || live_rc=$?

# Create a guaranteed dead PID from an exited subshell.
( : ) &
dead_sub_pid=$!
wait "$dead_sub_pid"
printf '%s\n' "$dead_sub_pid" > "$HYD_LOCK_WS/.hydrate.lock.d/pid"
reclaim_rc=0
PATH="$STUB_NPM_BIN:$PATH" SOLEUR_KB_SEMANTIC_INSTALL_DIR="$HYD_LOCK_WS" bash "$HYDRATE_SH" --plugin-root "$HYD_PLUGIN" >"$SANDBOX/c21b.out" 2>"$SANDBOX/c21b.err" || reclaim_rc=$?

if [[ "$live_rc" -eq 2 && "$reclaim_rc" -eq 0 && -f "$HYD_LOCK_WS/.soleur-package-lock.sha256" ]]; then
  pass "G3-hydrate-lockdir: live-PID lock refused (exit 2); dead-PID stale lock reclaimed atomically"
else
  fail "G3-hydrate-lockdir: live_rc=$live_rc reclaim_rc=$reclaim_rc"
fi

# ── Case 22: Structural lifecycle wiring across brainstorm, plan, work, review, and learnings-researcher ──
CASES_RUN=$((CASES_RUN + 1))
c22_ok=1
for sk in brainstorm plan work review; do
  sk_file="$REPO_ROOT/plugins/soleur/skills/$sk/SKILL.md"
  if ! grep -Fq 'skills/kb-search/references/phase-boundary-recall.md' "$sk_file"; then
    echo "  missing phase-boundary-recall.md pointer in $sk_file" >&2
    c22_ok=0
  fi
done
lr_file="$REPO_ROOT/plugins/soleur/agents/engineering/research/learnings-researcher.md"
# shellcheck disable=SC2016
if ! grep -Fq '"${CLAUDE_PLUGIN_ROOT}/skills/kb-search/scripts/kb-semantic-recall.sh"' "$lr_file"; then
  echo "  missing W6-anchored kb-semantic-recall.sh in $lr_file" >&2
  c22_ok=0
fi
if [[ "$c22_ok" -eq 1 ]]; then
  pass "G3-lifecycle-wiring: brainstorm/plan/work/review point to phase-boundary-recall.md and learnings-researcher anchors kb-semantic-recall.sh"
else
  fail "G3-lifecycle-wiring: missing lifecycle recall wiring"
fi

# Conservation + anti-vacuity floor (AP-023).
if [[ $((passes + fails)) -ne "$CASES_RUN" ]]; then
  printf '[FATAL] kb-semantic-stage2: conservation failed (passes=%s fails=%s cases=%s)\n' "$passes" "$fails" "$CASES_RUN" >&2
  exit 1
fi
MIN_CASES=22
if [[ "$CASES_RUN" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] kb-semantic-stage2: CASES_RUN=%s < MIN_CASES=%s\n' "$CASES_RUN" "$MIN_CASES" >&2
  exit 1
fi

echo "kb-semantic-stage2.test.sh: cases_run=${CASES_RUN} passes=${passes} fails=${fails}"
if [[ "$fails" -gt 0 ]]; then
  exit 1
fi
echo "kb-semantic-stage2: ok"
