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
out="$(SOLEUR_KB_SEMANTIC_INSTALL_DIR="$SANDBOX/absent-install" bash "$RECALL_SH" --plugin-root "$REAL_PLUGIN_ROOT" --workspace "$FIXTURE_WS" --model-dir "$TAMPER_MODELS" --scope learnings -- "sqlite" 2>"$SANDBOX/c8.err")" || rc=$?
err="$(cat "$SANDBOX/c8.err")"
if [[ "$rc" -ne 0 && "$err" == *"E_WEIGHT_SHA256_MISMATCH"* && ! -e "$FIXTURE_WS/.soleur" ]]; then
  pass "G2-tamper-no-deps: passive tampered weights fail loud with E_WEIGHT_SHA256_MISMATCH and zero .soleur/"
else
  fail "G2-tamper-no-deps: expected E_WEIGHT_SHA256_MISMATCH without .soleur/, got rc=$rc err=[$err]"
fi

# Build a stub plugin root with a programmable kb-semantic-cli.mjs for Cases 9–13, 16b, 23–24.
STUB_PLUGIN="$SANDBOX/stub-plugin"
STUB_MODELS="$SANDBOX/stub-models"
mkdir -p "$STUB_PLUGIN/lib/kb-semantic/node_modules/@huggingface/transformers" "$STUB_MODELS/Xenova/all-MiniLM-L6-v2"
printf '{"name":"@huggingface/transformers"}\n' > "$STUB_PLUGIN/lib/kb-semantic/node_modules/@huggingface/transformers/package.json"
printf '{"lockfileVersion":3,"packages":{"v":1}}\n' > "$STUB_PLUGIN/lib/kb-semantic/package-lock.json"
cat > "$STUB_PLUGIN/lib/kb-semantic-cli.mjs" <<'EOF'
import { writeFileSync } from "node:fs";
const mode = process.env.STUB_CLI_MODE || "ok";
const args = process.argv.slice(2);
if (mode === "verify-ok" && args[0] === "verify-weights") {
  if (process.env.STUB_VERIFY_MARKER) {
    writeFileSync(process.env.STUB_VERIFY_MARKER, "verified\n", "utf8");
  }
  process.stdout.write("ok Xenova/all-MiniLM-L6-v2 (5 files, 100 bytes)\n");
  process.exit(0);
}
if (mode === "ok" && args[0] === "query") {
  if (!args.includes("--no-embed-sync")) {
    process.stderr.write("kb-semantic-cli: E_TEST_MISSING_NO_EMBED_SYNC\n");
    process.exit(1);
  }
  if (process.env.STUB_EXPECT_QUERY) {
    const sepIdx = args.indexOf("--");
    if (sepIdx === -1 || args[sepIdx + 1] !== process.env.STUB_EXPECT_QUERY) {
      process.stderr.write(`kb-semantic-cli: E_TEST_QUERY_MISMATCH sep=${sepIdx} got=${args[sepIdx + 1]}\n`);
      process.exit(1);
    }
  }
  if (process.env.STUB_EXPECT_DEPS_DIR) {
    const dIdx = args.indexOf("--deps-dir");
    if (dIdx === -1 || args[dIdx + 1] !== process.env.STUB_EXPECT_DEPS_DIR) {
      process.stderr.write(`kb-semantic-cli: E_TEST_DEPS_DIR_MISMATCH got=${dIdx === -1 ? "none" : args[dIdx + 1]}\n`);
      process.exit(1);
    }
  }
  process.stdout.write("kb-semantic: WARN — oversized skipped\n");
  process.stdout.write("skipped (bare_repo)\n");
  const fixtureRel = "knowledge-base/project/learnings/sqlite-cache.md";
  process.stdout.write(`${fixtureRel}\t0.032000\tSQLite Cache Guide\n`);
  process.exit(0);
}
if (mode === "dup-warn") {
  const fixtureRel = "knowledge-base/project/learnings/sqlite-cache.md";
  process.stdout.write("kb-semantic: WARN — semantic index unavailable (ERR_MODULE_NOT_FOUND) — falling back to lexical search\n");
  process.stdout.write("kb-semantic: WARN — semantic index unavailable (ERR_MODULE_NOT_FOUND) — falling back to lexical search\n");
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
if (mode === "raw-esm-crash") {
  process.stderr.write("Error [ERR_MODULE_NOT_FOUND]: Cannot find module '/broken/relative.mjs'\n");
  process.exit(1);
}
if (mode === "mixed-busy-corrupt") {
  process.stderr.write("kb-semantic-cli: E_SQLITE_BUSY: locked\nSQLITE_CORRUPT database disk image is malformed\n");
  process.exit(1);
}
if (mode === "hang") {
  if (process.env.STUB_IGNORE_TERM === "1") {
    process.on("SIGTERM", () => {});
  }
  if (process.env.STUB_HANG_PID) {
    writeFileSync(process.env.STUB_HANG_PID, String(process.pid), "utf8");
  }
  if (process.env.STUB_HANG_MARKER) {
    writeFileSync(process.env.STUB_HANG_MARKER, "started\n", "utf8");
  }
  setTimeout(() => {
    if (process.env.STUB_SURVIVED_MARKER) {
      writeFileSync(process.env.STUB_SURVIVED_MARKER, "survived\n", "utf8");
    }
    process.stdout.write("SURVIVED_TIMEOUT\n");
    process.exit(42);
  }, 4000);
} else {
  process.stderr.write(`kb-semantic-cli: E_TEST_UNEXPECTED_CMD: mode=${mode} cmd=${args[0] || "none"}\n`);
  process.exit(1);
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

# ── Case 11: Closed passive allowlist (E_SQLITE_BUSY/E_READONLY_WORKSPACE silent; SQLITE_CORRUPT/unknown/raw-ESM/mixed fail-loud) ──
CASES_RUN=$((CASES_RUN + 1))
c11_ok=1
c11_fail_detail=""
for allow_mode in busy readonly; do
  out="" rc=0
  out="$(STUB_CLI_MODE="$allow_mode" bash "$RECALL_SH" --plugin-root "$STUB_PLUGIN" --workspace "$FIXTURE_WS" --model-dir "$STUB_MODELS" --scope learnings -- "sqlite" 2>"$SANDBOX/c11-$allow_mode.err")" || rc=$?
  if [[ "$rc" -ne 0 || -n "$out" || -s "$SANDBOX/c11-$allow_mode.err" ]]; then
    c11_ok=0
    c11_fail_detail="$c11_fail_detail allow:$allow_mode(rc=$rc)"
  fi
done
for spec in "corrupt:SQLITE_CORRUPT" "unknown:E_BOGUS_FAULT" "raw-esm-crash:ERR_MODULE_NOT_FOUND" "mixed-busy-corrupt:SQLITE_CORRUPT"; do
  loud_mode="${spec%%:*}"
  expect_tok="${spec#*:}"
  rc=0
  STUB_CLI_MODE="$loud_mode" bash "$RECALL_SH" --plugin-root "$STUB_PLUGIN" --workspace "$FIXTURE_WS" --model-dir "$STUB_MODELS" --scope learnings -- "sqlite" >"$SANDBOX/c11-$loud_mode.out" 2>"$SANDBOX/c11-$loud_mode.err" || rc=$?
  loud_err="$(cat "$SANDBOX/c11-$loud_mode.err" 2>/dev/null || true)"
  if [[ "$rc" -eq 0 || "$loud_err" != *"$expect_tok"* ]]; then
    c11_ok=0
    c11_fail_detail="$c11_fail_detail loud:$loud_mode(rc=$rc)"
  fi
done
if [[ "$c11_ok" -eq 1 ]]; then
  pass "G2-closed-allowlist: E_SQLITE_BUSY/E_READONLY_WORKSPACE degrade silently; corrupt/unknown/raw-ESM/mixed fail loud"
else
  fail "G2-closed-allowlist: failed:$c11_fail_detail"
fi

# ── Case 12: Watchdog SOLEUR_KB_SEMANTIC_TIMEOUT_SECS=1 under timeout AND fork-and-kill Perl fallback (incl. SIGTERM-ignoring child) ──
CASES_RUN=$((CASES_RUN + 1))
c12_t_mark="$SANDBOX/c12-t.mark"
c12_t_surv="$SANDBOX/c12-t.surv"
c12_p_mark="$SANDBOX/c12-p.mark"
c12_p_surv="$SANDBOX/c12-p.surv"
c12_k_mark="$SANDBOX/c12-k.mark"
c12_k_surv="$SANDBOX/c12-k.surv"
c12_k_pid="$SANDBOX/c12-k.pid"
out_t="" err_t="" rc_t=0
out_t="$(SOLEUR_KB_SEMANTIC_DEBUG=1 SOLEUR_KB_SEMANTIC_TIMEOUT_SECS=1 STUB_CLI_MODE=hang STUB_HANG_MARKER="$c12_t_mark" STUB_SURVIVED_MARKER="$c12_t_surv" bash "$RECALL_SH" --plugin-root "$STUB_PLUGIN" --workspace "$FIXTURE_WS" --model-dir "$STUB_MODELS" --scope learnings -- "sqlite" 2>"$SANDBOX/c12-t.err")" || rc_t=$?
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
out_p="$(PATH="$NO_TO_BIN" SOLEUR_KB_SEMANTIC_DEBUG=1 SOLEUR_KB_SEMANTIC_TIMEOUT_SECS=1 STUB_CLI_MODE=hang STUB_HANG_MARKER="$c12_p_mark" STUB_SURVIVED_MARKER="$c12_p_surv" bash "$RECALL_SH" --plugin-root "$STUB_PLUGIN" --workspace "$FIXTURE_WS" --model-dir "$STUB_MODELS" --scope learnings -- "sqlite" 2>"$SANDBOX/c12-p.err")" || rc_p=$?
err_p="$(cat "$SANDBOX/c12-p.err")"

# SIGTERM-ignoring child under Perl watchdog must be SIGKILL-reaped before the 4s expiry sentinel writes.
out_k="" err_k="" rc_k=0
out_k="$(PATH="$NO_TO_BIN" SOLEUR_KB_SEMANTIC_TIMEOUT_SECS=1 STUB_CLI_MODE=hang STUB_IGNORE_TERM=1 STUB_HANG_MARKER="$c12_k_mark" STUB_SURVIVED_MARKER="$c12_k_surv" STUB_HANG_PID="$c12_k_pid" bash "$RECALL_SH" --plugin-root "$STUB_PLUGIN" --workspace "$FIXTURE_WS" --model-dir "$STUB_MODELS" --scope learnings -- "sqlite" 2>"$SANDBOX/c12-k.err")" || rc_k=$?
err_k="$(cat "$SANDBOX/c12-k.err")"
k_alive=0
if [[ -f "$c12_k_pid" ]]; then
  k_pid="$(cat "$c12_k_pid")"
  if [[ -n "$k_pid" ]] && kill -0 "$k_pid" 2>/dev/null; then
    k_alive=1
    kill -9 "$k_pid" 2>/dev/null || true
  fi
fi

if [[ "$rc_t" -eq 0 && -z "$out_t" && -f "$c12_t_mark" && ! -e "$c12_t_surv" && "$err_t" == *"reason=passive_timeout"* && "$err_t" != *"Alarm clock"* \
  && "$rc_p" -eq 0 && -z "$out_p" && -f "$c12_p_mark" && ! -e "$c12_p_surv" && "$err_p" == *"reason=passive_timeout"* && "$err_p" != *"Alarm clock"* \
  && "$rc_k" -eq 0 && -z "$out_k" && -z "$err_k" && -f "$c12_k_mark" && ! -e "$c12_k_surv" && "$k_alive" -eq 0 ]]; then
  pass "G2-watchdog: 1s timeout executes, reaps SIGTERM-ignoring child before expiry, and degrades silently under both timeout and Perl watchdog"
else
  fail "G2-watchdog: t(rc=$rc_t mark=$(test -f "$c12_t_mark" && echo y || echo n) surv=$(test -e "$c12_t_surv" && echo y || echo n)) p(rc=$rc_p mark=$(test -f "$c12_p_mark" && echo y || echo n) surv=$(test -e "$c12_p_surv" && echo y || echo n)) k(rc=$rc_k alive=$k_alive surv=$(test -e "$c12_k_surv" && echo y || echo n))"
fi

# ── Case 13: Leading-dash query + shell metacharacters + SOLEUR_KB_SEMANTIC_DEBUG=1 never leaks query or HOME ──
CASES_RUN=$((CASES_RUN + 1))
# shellcheck disable=SC2016
SECRET_Q='--ignore-scripts $(id) "SECRET_QUERY_SENTINEL_42"'
out="" err="" rc=0
out="$(SOLEUR_KB_SEMANTIC_DEBUG=1 STUB_CLI_MODE=ok STUB_EXPECT_QUERY="$SECRET_Q" bash "$RECALL_SH" --plugin-root "$STUB_PLUGIN" --workspace "$FIXTURE_WS" --model-dir "$STUB_MODELS" --scope learnings -- "$SECRET_Q" 2>"$SANDBOX/c13.err")" || rc=$?
err="$(cat "$SANDBOX/c13.err")"
if [[ "$rc" -eq 0 && "$err" == *"kb-semantic-debug: mode=passive"* && "$err" != *"SECRET_QUERY_SENTINEL_42"* && "$err" != *"$ISO_HOME"* ]]; then
  pass "G2-debug-trace: leading-dash/metachar query forwarded after -- and SOLEUR_KB_SEMANTIC_DEBUG=1 omits query/HOME"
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
out="$(SOLEUR_KB_SEMANTIC_INSTALL_DIR="$SANDBOX/absent-install" bash "$RECALL_SH" --explicit --plugin-root "$REAL_PLUGIN_ROOT" --workspace "$EXP_FIXTURE_WS" --scope learnings -- "SQLite Cache" 2>"$SANDBOX/c16.err")" || rc=$?
warn_cnt="$(printf '%s\n' "$out" | grep -c '^kb-semantic: WARN' || true)"
s1_line="$(printf '%s\n' "$out" | grep -n '1\. bash .*hydrate-kb-semantic-deps\.sh' | cut -d: -f1 | head -1)"
s2_line="$(printf '%s\n' "$out" | grep -n '2\. bash .*--download-weights' | cut -d: -f1 | head -1)"
s3_line="$(printf '%s\n' "$out" | grep -n '3\. bash .*--index' | cut -d: -f1 | head -1)"
# Also test duplicate-WARN deduplication via stub emitting 2 identical WARN lines.
dup_out="" dup_rc=0
dup_out="$(STUB_CLI_MODE=dup-warn bash "$RECALL_SH" --explicit --plugin-root "$STUB_PLUGIN" --workspace "$FIXTURE_WS" --model-dir "$STUB_MODELS" --scope learnings -- "sqlite" 2>"$SANDBOX/c16-dup.err")" || dup_rc=$?
dup_warn_cnt="$(printf '%s\n' "$dup_out" | grep -c '^kb-semantic: WARN' || true)"
if [[ "$rc" -eq 0 && "$warn_cnt" -eq 1 && -n "$s1_line" && -n "$s2_line" && -n "$s3_line" \
  && "$s1_line" -lt "$s2_line" && "$s2_line" -lt "$s3_line" \
  && "$out" == *"sqlite-cache.md"* && "$dup_rc" -eq 0 && "$dup_warn_cnt" -eq 1 ]]; then
  pass "G2-explicit-remediation: --explicit deduplicates WARN, prints 1->2->3 remediation, and returns lexical FTS5 hit"
else
  fail "G2-explicit-remediation: rc=$rc warn_cnt=$warn_cnt order=($s1_line,$s2_line,$s3_line) dup_rc=$dup_rc dup_warn_cnt=$dup_warn_cnt"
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
if [[ "$*" != "ci --ignore-scripts --no-audit --no-fund --silent" ]]; then
  echo "unexpected npm argv: $*" >&2
  exit 64
fi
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
  NODE_TLS_REJECT_UNAUTHORIZED="0" \
  NODE_PATH="/tmp/evil-node-path" \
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
stage_left="$(find "$HYD_INST" -maxdepth 1 -name '.stage.*' | wc -l | tr -d ' ')"
if [[ "$rc" -eq 0 && "$check_ok_rc" -eq 0 && "$check_drift_rc" -eq 1 && "$mjs_count" -eq 0 && "$stage_left" -eq 0 \
  && ! -e "$HYD_INST/.npmrc" \
  && ! -e "$HYD_INST/.hydrate.lock.d" \
  && -f "$HYD_INST/.soleur-package-lock.sha256" \
  && -f "$STAGE_CAP" \
  && "$(grep -c '^NPM_CONFIG_USERCONFIG=/dev/null$' "$ENV_CAP" || true)" -eq 1 \
  && "$(grep -c '^NPM_CONFIG_GLOBALCONFIG=/dev/null$' "$ENV_CAP" || true)" -eq 1 \
  && "$(grep -c '^NPM_CONFIG_REGISTRY=https://registry\.npmjs\.org/$' "$ENV_CAP" || true)" -eq 1 \
  && "$(grep -c '^NPM_CONFIG_STRICT_SSL=true$' "$ENV_CAP" || true)" -eq 1 \
  && "$(grep -c '^NPM_CONFIG_IGNORE_SCRIPTS=true$' "$ENV_CAP" || true)" -eq 1 ]] \
  && ! grep -qiE '^(npm_token|node_auth_token|node_options|node_tls_reject_unauthorized|node_path)=' "$ENV_CAP" \
  && ! grep -q 'evil\.invalid' "$ENV_CAP"; then
  pass "G3-hydrate-clean: hydrates ONLY node_modules+stamp, stages .npmrc, scrubs/pins env, cleans lock/stage, --check=0 & drift=1"
else
  fail "G3-hydrate-clean: rc=$rc check_ok=$check_ok_rc check_drift=$check_drift_rc mjs=$mjs_count stage_left=$stage_left"
fi

# ── Case 18: Rollback on failing npm ci (exit 3) preserves V1 node_modules AND V1 stamp, releases lock/stage ──
CASES_RUN=$((CASES_RUN + 1))
v1_stamp="$(cat "$HYD_INST/.soleur-package-lock.sha256")"
fail_rc=0
PATH="$STUB_NPM_BIN:$PATH" \
  SOLEUR_KB_SEMANTIC_INSTALL_DIR="$HYD_INST" \
  STUB_NPM_FAIL=1 \
  bash "$HYDRATE_SH" --plugin-root "$HYD_PLUGIN_V2" >"$SANDBOX/c18.out" 2>"$SANDBOX/c18.err" || fail_rc=$?
after_stamp="$(cat "$HYD_INST/.soleur-package-lock.sha256" 2>/dev/null || true)"
after_ver="$(cat "$HYD_INST/node_modules/@huggingface/transformers/package.json" 2>/dev/null || true)"
c18_stage_left="$(find "$HYD_INST" -maxdepth 1 -name '.stage.*' | wc -l | tr -d ' ')"
if [[ "$fail_rc" -eq 3 && "$after_stamp" == "$v1_stamp" && "$after_ver" == *'"1.0.0"'* && ! -e "$HYD_INST/.hydrate.lock.d" && "$c18_stage_left" -eq 0 ]]; then
  pass "G3-hydrate-rollback: failing npm ci exits 3, leaves V1 node_modules+stamp intact, cleans lock/stage"
else
  fail "G3-hydrate-rollback: fail_rc=$fail_rc stage_left=$c18_stage_left stamp_match=$(test "$after_stamp" = "$v1_stamp" && echo yes || echo no)"
fi

# ── Case 19: Interrupted-swap recovery (all 3 half-states: missing NM, orphan NM_OLD, and NM+STAMP_OLD without LOCK_STAMP) ──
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

HYD_REC3="$SANDBOX/hyd-rec3"
mkdir -p "$HYD_REC3/node_modules/@huggingface/transformers"
printf '{"name":"@huggingface/transformers","version":"0.9.0"}\n' > "$HYD_REC3/node_modules/@huggingface/transformers/package.json"
printf '%s\n' "$v1_stamp" > "$HYD_REC3/.soleur-package-lock.sha256.old"
rec3_rc=0
PATH="$STUB_NPM_BIN:$PATH" \
  SOLEUR_KB_SEMANTIC_INSTALL_DIR="$HYD_REC3" \
  STUB_NPM_FAIL=1 \
  bash "$HYDRATE_SH" --plugin-root "$HYD_PLUGIN_V2" >"$SANDBOX/c19c.out" 2>"$SANDBOX/c19c.err" || rec3_rc=$?

if [[ "$rec1_rc" -eq 3 && -f "$HYD_REC1/node_modules/@huggingface/transformers/package.json" && -f "$HYD_REC1/.soleur-package-lock.sha256" \
  && "$rec2_rc" -eq 0 && ! -e "$HYD_REC2/.node_modules.old" \
  && "$rec3_rc" -eq 3 && -f "$HYD_REC3/.soleur-package-lock.sha256" && ! -e "$HYD_REC3/.soleur-package-lock.sha256.old" ]]; then
  pass "G3-hydrate-recovery: all 3 interrupted-swap half-states recovered cleanly"
else
  fail "G3-hydrate-recovery: rec1_rc=$rec1_rc rec2_rc=$rec2_rc rec3_rc=$rec3_rc"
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

if [[ "$live_rc" -eq 2 && "$(cat "$SANDBOX/c21a.err")" == *"another hydration is currently in progress"* \
  && "$reclaim_rc" -eq 0 && -f "$HYD_LOCK_WS/.soleur-package-lock.sha256" && ! -e "$HYD_LOCK_WS/.hydrate.lock.d" ]]; then
  pass "G3-hydrate-lockdir: live-PID lock refused (exit 2); dead-PID stale lock reclaimed and released cleanly"
else
  fail "G3-hydrate-lockdir: live_rc=$live_rc reclaim_rc=$reclaim_rc lock_left=$(test -e "$HYD_LOCK_WS/.hydrate.lock.d" && echo yes || echo no)"
fi

# ── Case 22: Structural lifecycle wiring across brainstorm, plan, work, review, and learnings-researcher ──
CASES_RUN=$((CASES_RUN + 1))
c22_ok=1
for sk in brainstorm plan work review; do
  sk_file="$REPO_ROOT/plugins/soleur/skills/$sk/SKILL.md"
  # shellcheck disable=SC2016
  if ! grep -Fq '${CLAUDE_PLUGIN_ROOT}/skills/kb-search/references/phase-boundary-recall.md' "$sk_file"; then
    echo "  missing anchored phase-boundary-recall.md pointer in $sk_file" >&2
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
  pass "G3-lifecycle-wiring: brainstorm/plan/work/review anchor phase-boundary-recall.md and learnings-researcher anchors kb-semantic-recall.sh"
else
  fail "G3-lifecycle-wiring: missing lifecycle recall wiring"
fi

# ── Case 23: Hydrated --deps-dir handoff (override + XDG), lockfile-drift fallback, nested symlink fail-loud, and octal --limit cap ──
CASES_RUN=$((CASES_RUN + 1))
# 23a: Explicit SOLEUR_KB_SEMANTIC_INSTALL_DIR override forwards --deps-dir "$HYD_INST"
c23a_out="" c23a_rc=0
c23a_out="$(SOLEUR_KB_SEMANTIC_INSTALL_DIR="$HYD_INST" STUB_CLI_MODE=ok STUB_EXPECT_DEPS_DIR="$HYD_INST" bash "$RECALL_SH" --plugin-root "$STUB_PLUGIN_NODEPS" --workspace "$FIXTURE_WS" --model-dir "$STUB_MODELS" --scope learnings -- "sqlite" 2>"$SANDBOX/c23a.err")" || c23a_rc=$?
# 23b: Default XDG_DATA_HOME/soleur-kb-semantic forwards --deps-dir without override
XDG_HYD_ROOT="$SANDBOX/xdg-hyd-root"
mkdir -p "$XDG_HYD_ROOT"
cp -R "$HYD_INST" "$XDG_HYD_ROOT/soleur-kb-semantic"
c23b_out="" c23b_rc=0
c23b_out="$(XDG_DATA_HOME="$XDG_HYD_ROOT" STUB_CLI_MODE=ok STUB_EXPECT_DEPS_DIR="$XDG_HYD_ROOT/soleur-kb-semantic" bash "$RECALL_SH" --plugin-root "$STUB_PLUGIN_NODEPS" --workspace "$FIXTURE_WS" --model-dir "$STUB_MODELS" --scope learnings -- "sqlite" 2>"$SANDBOX/c23b.err")" || c23b_rc=$?
# 23c: Drifted lockfile SHA falls back to DEPS_TIER=missing (verify-weights runs, empty exit 0)
STUB_PLUGIN_DRIFT="$SANDBOX/stub-plugin-drift"
mkdir -p "$STUB_PLUGIN_DRIFT/lib/kb-semantic"
cp "$STUB_PLUGIN/lib/kb-semantic-cli.mjs" "$STUB_PLUGIN_DRIFT/lib/kb-semantic-cli.mjs"
printf '{"lockfileVersion":3,"packages":{"v":999}}\n' > "$STUB_PLUGIN_DRIFT/lib/kb-semantic/package-lock.json"
c23c_mark="$SANDBOX/c23c.verify.mark"
c23c_out="" c23c_rc=0
c23c_out="$(SOLEUR_KB_SEMANTIC_INSTALL_DIR="$HYD_INST" STUB_CLI_MODE=verify-ok STUB_VERIFY_MARKER="$c23c_mark" bash "$RECALL_SH" --plugin-root "$STUB_PLUGIN_DRIFT" --workspace "$FIXTURE_WS" --model-dir "$STUB_MODELS" --scope learnings -- "sqlite" 2>"$SANDBOX/c23c.err")" || c23c_rc=$?
# 23d: Nested symlink at hydrated package.json fails loud with E_SYMLINK_REFUSED
NESTED_SYM="$SANDBOX/nested-sym-deps"
mkdir -p "$NESTED_SYM/node_modules/@huggingface/transformers"
ln -s "$HYD_INST/node_modules/@huggingface/transformers/package.json" "$NESTED_SYM/node_modules/@huggingface/transformers/package.json"
c23d_rc=0
SOLEUR_KB_SEMANTIC_INSTALL_DIR="$NESTED_SYM" bash "$RECALL_SH" --plugin-root "$STUB_PLUGIN_NODEPS" --workspace "$FIXTURE_WS" --model-dir "$STUB_MODELS" --scope learnings -- "sqlite" >"$SANDBOX/c23d.out" 2>"$SANDBOX/c23d.err" || c23d_rc=$?
# 23e: Leading-zero octal --limit 060 (> 50) rejected with exit 2
c23e_rc=0
bash "$RECALL_SH" --plugin-root "$STUB_PLUGIN" --workspace "$FIXTURE_WS" --limit 060 -- "sqlite" >"$SANDBOX/c23e.out" 2>"$SANDBOX/c23e.err" || c23e_rc=$?
if [[ "$c23a_rc" -eq 0 && "$c23a_out" == "$fixture_expected_row" \
  && "$c23b_rc" -eq 0 && "$c23b_out" == "$fixture_expected_row" \
  && "$c23c_rc" -eq 0 && -z "$c23c_out" && -f "$c23c_mark" \
  && "$c23d_rc" -ne 0 && "$(cat "$SANDBOX/c23d.err")" == *"E_SYMLINK_REFUSED"* \
  && "$c23e_rc" -eq 2 ]]; then
  pass "G2-deps-handoff-and-guards: hydrated override/XDG forward --deps-dir, drift falls back, nested symlink fails loud, octal --limit rejected"
else
  fail "G2-deps-handoff-and-guards: a=$c23a_rc b=$c23b_rc c=$c23c_rc d=$c23d_rc e=$c23e_rc"
fi

# ── Case 24: --download-weights and --index refusal contracts (missing CLI, missing deps/weights, dangling symlink) ──
CASES_RUN=$((CASES_RUN + 1))
c24a_rc=0
bash "$RECALL_SH" --download-weights --plugin-root "$HOSTED_PLUGIN" >"$SANDBOX/c24a.out" 2>"$SANDBOX/c24a.err" || c24a_rc=$?
c24b_rc=0
SOLEUR_KB_SEMANTIC_INSTALL_DIR="$SANDBOX/absent-install" bash "$RECALL_SH" --index --plugin-root "$REAL_PLUGIN_ROOT" --workspace "$FIXTURE_WS" >"$SANDBOX/c24b.out" 2>"$SANDBOX/c24b.err" || c24b_rc=$?
c24c_rc=0
bash "$RECALL_SH" --index --plugin-root "$STUB_PLUGIN" --workspace "$FIXTURE_WS" --model-dir "$DANGLE_MODELS" >"$SANDBOX/c24c.out" 2>"$SANDBOX/c24c.err" || c24c_rc=$?
if [[ "$c24a_rc" -eq 1 && "$(cat "$SANDBOX/c24a.err")" == *"E_CLI_UNAVAILABLE"* \
  && "$c24b_rc" -eq 1 && "$(cat "$SANDBOX/c24b.err")" == *"hydrate-kb-semantic-deps.sh"* \
  && "$c24c_rc" -eq 1 && "$(cat "$SANDBOX/c24c.err")" == *"E_SYMLINK_REFUSED"* ]]; then
  pass "G2-download-and-index-refusals: --download-weights/--index enforce CLI, setup remediation, and symlink refusal"
else
  fail "G2-download-and-index-refusals: a=$c24a_rc b=$c24b_rc c=$c24c_rc"
fi

# ── Case 25: Check-10 probe scripts/probe-kb-semantic-stage2.sh passes even under hostile caller env ──
CASES_RUN=$((CASES_RUN + 1))
c25_out="" c25_rc=0
c25_out="$(SOLEUR_KB_SEMANTIC_DEBUG=1 SOLEUR_KB_SEMANTIC_INSTALL_DIR="$HYD_LINK" bash "$REPO_ROOT/scripts/probe-kb-semantic-stage2.sh" 2>"$SANDBOX/c25.err")" || c25_rc=$?
if [[ "$c25_rc" -eq 0 && "$c25_out" == "kb_semantic_stage2=ok" ]]; then
  pass "G3-stage2-probe: scripts/probe-kb-semantic-stage2.sh succeeds under hostile env with kb_semantic_stage2=ok"
else
  fail "G3-stage2-probe: rc=$c25_rc out=[$c25_out] err=[$(cat "$SANDBOX/c25.err")]"
fi

# Conservation + anti-vacuity floor (AP-023).
if [[ $((passes + fails)) -ne "$CASES_RUN" ]]; then
  printf '[FATAL] kb-semantic-stage2: conservation failed (passes=%s fails=%s cases=%s)\n' "$passes" "$fails" "$CASES_RUN" >&2
  exit 1
fi
MIN_CASES=25
if [[ "$CASES_RUN" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] kb-semantic-stage2: CASES_RUN=%s < MIN_CASES=%s\n' "$CASES_RUN" "$MIN_CASES" >&2
  exit 1
fi

echo "kb-semantic-stage2.test.sh: cases_run=${CASES_RUN} passes=${passes} fails=${fails}"
if [[ "$fails" -gt 0 ]]; then
  exit 1
fi
echo "kb-semantic-stage2: ok"
