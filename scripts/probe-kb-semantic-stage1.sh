#!/usr/bin/env bash
# Discoverability probe for Stage 1 kb-semantic (Check 10 bwrap-safe, read-only, no SSH).
# Runs static/JSON checks via /usr/bin/python3 so nvm/mise $HOME-installed node never breaks
# Check 10's `--tmpfs /home` sandbox, and runs an optional :memory: node:sqlite FTS5 check
# when `node >= 22.13` is on PATH. Emits zero stdout on failure (diagnostics to stderr).
set -uo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"
if [[ -z "$REPO_ROOT" ]]; then
  echo "probe-kb-semantic-stage1: unable to resolve git root" >&2
  exit 1
fi

if ! /usr/bin/python3 - "$REPO_ROOT" >&2 <<'PYEOF'; then
import glob, json, os, re, sys

root = sys.argv[1]

# 1. Verify embedder.mjs carries pinned MODEL_MANIFEST SHA256s and <= 47_185_920 cap.
embedder_path = os.path.join(root, "plugins/soleur/lib/kb-semantic/embedder.mjs")
if not os.path.isfile(embedder_path):
    print(f"missing {embedder_path}")
    sys.exit(1)
src = open(embedder_path, "r", encoding="utf-8").read()
if "MAX_MODEL_BUNDLE_BYTES = 47_185_920" not in src:
    print("embedder.mjs missing MAX_MODEL_BUNDLE_BYTES = 47_185_920")
    sys.exit(1)
shas = re.findall(r'sha256:\s*"([0-9a-f]{64})"', src)
if len(shas) < 5:
    print(f"embedder.mjs expected >=5 pinned sha256 digests, found {len(shas)}")
    sys.exit(1)
if "allowRemoteModels = false" not in src or "useFSCache = false" not in src:
    print("embedder.mjs missing offline guard assignments")
    sys.exit(1)

# 2. Verify committed ADR exists (ordinal-agnostic glob).
adr_matches = glob.glob(
    os.path.join(root, "knowledge-base/engineering/architecture/decisions/ADR-*-adopt-local-hybrid-kb-semantic-retrieval.md")
)
if not adr_matches:
    print("missing ADR-*-adopt-local-hybrid-kb-semantic-retrieval.md")
    sys.exit(1)

# 3. Verify committed metrics JSON records stage3_gate.passed == true.
metrics_path = os.path.join(root, "knowledge-base/project/learning-retrieval-metrics-2026-12-01.json")
if not os.path.isfile(metrics_path):
    print(f"missing {metrics_path}")
    sys.exit(1)
metrics = json.load(open(metrics_path, "r", encoding="utf-8"))
gate = metrics.get("stage3_gate") or {}
if gate.get("passed") is not True:
    print(f"stage3_gate.passed is not true: {gate}")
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
