#!/usr/bin/env bash
# Check-10 bwrap-safe discoverability probe for Stage 2 kb-semantic (#13310, ADR-337).
# Zero network, zero Node/$HOME dependency, zero stdout on failure.
set -uo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"
if [[ -z "$REPO_ROOT" ]]; then
  REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi
RECALL_SH="$REPO_ROOT/plugins/soleur/skills/kb-search/scripts/kb-semantic-recall.sh"

/usr/bin/python3 - "$REPO_ROOT" >&2 <<'PYEOF' || exit 1
import hashlib, os, sys

root = sys.argv[1]
required = [
    "plugins/soleur/skills/kb-search/SKILL.md",
    "plugins/soleur/skills/kb-search/references/phase-boundary-recall.md",
    "plugins/soleur/skills/kb-search/scripts/hydrate-kb-semantic-deps.sh",
    "plugins/soleur/skills/kb-search/scripts/kb-semantic-recall.sh",
]
for rel in required:
    if not os.path.isfile(os.path.join(root, rel)):
        sys.exit(f"missing {rel}")
if os.path.exists(os.path.join(root, "plugins/soleur/skills/kb-search/scripts/kb-search-cache.sh")):
    sys.exit("retired kb-search-cache.sh still exists")
ref = open(os.path.join(root, required[1]), encoding="utf-8").read()
if "${CLAUDE_PLUGIN_ROOT}/" in ref:
    sys.exit("loader token leaked into phase-boundary-recall.md")
shas_ts = open(os.path.join(root, "apps/web-platform/lib/legal/legal-doc-shas.ts"), encoding="utf-8").read()
for doc in ("privacy-policy", "gdpr-policy", "data-protection-disclosure"):
    digest = hashlib.sha256(open(os.path.join(root, f"docs/legal/{doc}.md"), "rb").read()).hexdigest()
    if digest not in shas_ts:
        sys.exit(f"legal-doc-shas.ts drift for {doc}")
PYEOF

# Pre-node passive ENOENT check (0 forks, hosted Concierge simulation).
ENOENT_DIR="$(mktemp -d -t probe-kb-s2.XXXXXXXX)" || exit 1
trap 'rm -rf "$ENOENT_DIR"' EXIT
out="$(env -u SOLEUR_KB_SEMANTIC_DEBUG -u SOLEUR_KB_SEMANTIC_INSTALL_DIR -u SOLEUR_KB_SEMANTIC_MODEL_DIR HOME="$ENOENT_DIR" XDG_DATA_HOME="$ENOENT_DIR" bash "$RECALL_SH" --plugin-root "$ENOENT_DIR" --workspace "$REPO_ROOT" --scope adrs -- "local retrieval" 2>"$ENOENT_DIR/err")" || exit 1
[[ -z "$out" && ! -s "$ENOENT_DIR/err" ]] || { cat "$ENOENT_DIR/err" >&2; exit 1; }

echo "kb_semantic_stage2=ok"
