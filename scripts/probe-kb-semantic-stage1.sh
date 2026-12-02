#!/usr/bin/env bash
# Discoverability probe for Stage 1 kb-semantic (Check 10 bwrap-safe, read-only, no SSH).
# Runs static/JSON checks via /usr/bin/python3 so nvm/mise $HOME-installed node never breaks
# Check 10's `--tmpfs /home` sandbox, and runs an optional :memory: node:sqlite FTS5 check
# when `node >= 22.13` is on PATH. Emits zero stdout on failure (diagnostics to stderr).
set -uo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"
if [[ -z "$REPO_ROOT" ]]; then
  SCRIPT_DIR_PROBE="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || true)"
  if [[ -n "$SCRIPT_DIR_PROBE" && -d "$SCRIPT_DIR_PROBE/../plugins/soleur/lib/kb-semantic" ]]; then
    REPO_ROOT="$(cd "$SCRIPT_DIR_PROBE/.." && pwd)"
  fi
fi
if [[ -z "$REPO_ROOT" ]]; then
  echo "probe-kb-semantic-stage1: unable to resolve repo root" >&2
  exit 1
fi

if ! /usr/bin/python3 - "$REPO_ROOT" >&2 <<'PYEOF'; then
import glob, json, os, re, sys

root = sys.argv[1]

def strip_js_comments(src: str, *, mask_strings: bool = False) -> str:
    # Strip /* ... */ and // ... comments while respecting single-line strings and template literals.
    pattern = re.compile(r'"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\'|`(?:\\.|[^`\\])*`|/\*[\s\S]*?\*/|//[^\n]*')
    kept = {'"1"', "'1'"}
    def repl(m):
        tok = m.group(0)
        if tok[0] in ('"', "'", "`"):
            if mask_strings:
                return tok if tok in kept else '""'
            return tok
        return ""
    return pattern.sub(repl, src)

# 1. Verify embedder.mjs carries pinned MODEL_MANIFEST SHA256s, <= 47_185_920 cap, and offline pins.
embedder_path = os.path.join(root, "plugins/soleur/lib/kb-semantic/embedder.mjs")
if not os.path.isfile(embedder_path):
    print(f"missing {embedder_path}")
    sys.exit(1)
with open(embedder_path, "r", encoding="utf-8") as fh:
    raw_src = fh.read()
code = strip_js_comments(raw_src, mask_strings=False)
masked_code = strip_js_comments(raw_src, mask_strings=True)

if not re.search(r'\bMAX_MODEL_BUNDLE_BYTES\s*=\s*47_185_920\b', masked_code):
    print("embedder.mjs missing MAX_MODEL_BUNDLE_BYTES = 47_185_920")
    sys.exit(1)
shas = re.findall(r'sha256\s*:\s*"([0-9a-f]{64})"', code)
if len(shas) < 5:
    print(f"embedder.mjs expected >=5 pinned sha256 digests, found {len(shas)}")
    sys.exit(1)
for needle in ("allowRemoteModels = false", "useFSCache = false", 'HF_HUB_DISABLE_TELEMETRY = "1"'):
    if needle not in masked_code:
        print(f"embedder.mjs missing offline guard assignment: {needle}")
        sys.exit(1)

# 2. Verify committed ADR exists (ordinal-agnostic glob).
adr_matches = sorted(glob.glob(
    os.path.join(root, "knowledge-base/engineering/architecture/decisions/ADR-*-adopt-local-hybrid-kb-semantic-retrieval.md")
))
if not adr_matches:
    print("missing ADR-*-adopt-local-hybrid-kb-semantic-retrieval.md")
    sys.exit(1)

# 3. Verify latest schema>=3 committed metrics JSON records passing stage3_gate with real thresholds.
metrics_candidates = sorted(glob.glob(
    os.path.join(root, "knowledge-base/project/learning-retrieval-metrics-*.json")
), reverse=True)
if not metrics_candidates:
    print("missing knowledge-base/project/learning-retrieval-metrics-*.json")
    sys.exit(1)

matched_metrics = None
for mp in metrics_candidates:
    try:
        with open(mp, "r", encoding="utf-8") as fh:
            data = json.load(fh)
    except (OSError, json.JSONDecodeError) as exc:
        print(f"failed to parse {mp}: {exc}")
        sys.exit(1)
    if isinstance(data, dict) and int(data.get("schema", 0)) >= 3 and isinstance(data.get("stage3_gate"), dict):
        matched_metrics = (mp, data)
        break

if matched_metrics is None:
    print("no schema>=3 learning-retrieval-metrics-*.json with stage3_gate found")
    sys.exit(1)

mp, metrics = matched_metrics
gate = metrics["stage3_gate"]
if gate.get("passed") is not True:
    print(f"{mp}: stage3_gate.passed is not true: {gate}")
    sys.exit(1)
if float(gate.get("r5_heavy_hybrid", 0)) < 0.40:
    print(f"{mp}: stage3_gate.r5_heavy_hybrid < 0.40: {gate}")
    sys.exit(1)
if int(gate.get("degraded_count", 1)) != 0:
    print(f"{mp}: stage3_gate.degraded_count != 0: {gate}")
    sys.exit(1)
PYEOF
  exit 1
fi

sqlite_checked="skipped_no_node"
if command -v node >/dev/null 2>&1; then
  node_ver="$(node -p 'process.versions.node' 2>/dev/null || echo '0.0.0')"
  if /usr/bin/python3 -c '
import sys
parts = [int(x) for x in sys.argv[1].split(".")[:2]]
sys.exit(0 if (parts[0], parts[1]) >= (22, 13) else 1)
' "$node_ver" 2>/dev/null; then
    if node --no-warnings=ExperimentalWarning --input-type=module -e '
      import { DatabaseSync } from "node:sqlite";
      const db = new DatabaseSync(":memory:");
      db.exec("CREATE VIRTUAL TABLE t USING fts5(body);");
      db.prepare("INSERT INTO t VALUES (?)").run("ok");
      const r = db.prepare("SELECT body FROM t WHERE t MATCH ?").get("ok");
      if (!r || r.body !== "ok") process.exit(1);
    ' >/dev/null 2>&1; then
      sqlite_checked="yes"
    else
      echo "probe-kb-semantic-stage1: node:sqlite FTS5 runtime check failed on node ${node_ver}" >&2
      exit 1
    fi
  else
    sqlite_checked="skipped_old_node"
  fi
fi

echo "kb_semantic_stage1=ok sqlite_checked=${sqlite_checked}"
