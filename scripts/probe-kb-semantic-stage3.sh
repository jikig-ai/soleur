#!/usr/bin/env bash
# Fast (<1s) Check 10 discoverability probe for Stage 3 KB semantic rollout (#13311, ADR-337).
# Verifies:
#   1. 4-file offline-core mirror + NOTICE SHA256 parity (kb-semantic-cli.mjs absent)
#   2. FLAG_KB_SEMANTIC_SEARCH 3-way lockstep (server.ts, flip.sh, .env.example)
#   3. Dockerfile weight-bake step sits ABOVE ARG BUILD_VERSION and BUILD_SHA
#   4. legal-doc-shas.ts parity against canonical docs/legal/*.md
set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO_ROOT"

# 1. 4-file mirror parity + CLI absence
for f in paths.mjs store.mjs embedder.mjs search.mjs NOTICE; do
  src="plugins/soleur/lib/kb-semantic/$f"
  dst="apps/web-platform/lib/kb-semantic/$f"
  if [[ ! -f "$src" || ! -f "$dst" ]]; then
    echo "FAIL: missing mirror pair $src <-> $dst" >&2
    exit 1
  fi
  h1="$(sha256sum "$src" | awk '{print $1}')"
  h2="$(sha256sum "$dst" | awk '{print $1}')"
  if [[ "$h1" != "$h2" ]]; then
    echo "FAIL: mirror SHA256 drift on $f ($h1 != $h2)" >&2
    exit 1
  fi
done
if [[ -e "apps/web-platform/lib/kb-semantic/kb-semantic-cli.mjs" ]]; then
  echo "FAIL: kb-semantic-cli.mjs must never be mirrored into apps/web-platform" >&2
  exit 1
fi

# 2. Flagsmith 3-way lockstep
grep -qF '"kb-semantic-search": "FLAG_KB_SEMANTIC_SEARCH"' apps/web-platform/lib/feature-flags/server.ts
grep -qF '["kb-semantic-search"]="FLAG_KB_SEMANTIC_SEARCH"' plugins/soleur/skills/flag-set-role/scripts/flip.sh
grep -qF 'FLAG_KB_SEMANTIC_SEARCH=0' apps/web-platform/.env.example

# 3. Dockerfile weight-bake ordering above ARG BUILD_VERSION
bake_line="$(grep -m1 -n 'bake-kb-semantic-weights.mjs /usr/local/share/soleur/models' apps/web-platform/Dockerfile | cut -d: -f1)" || true
# The runner stage's line, not the builder stage's: the builder declares its own pair for the client bundle.
ver_line="$(awk '/^FROM .* AS runner$/ {r=1} r && /^ARG BUILD_VERSION/ {print NR; exit}' apps/web-platform/Dockerfile)" || true
if [[ -z "$bake_line" || -z "$ver_line" || "$bake_line" -ge "$ver_line" ]]; then
  echo "FAIL: Dockerfile weight-bake ($bake_line) must precede ARG BUILD_VERSION ($ver_line)" >&2
  exit 1
fi

# 4. Legal doc SHA pins match canonical docs/legal/*.md
for doc in privacy-policy gdpr-policy data-protection-disclosure; do
  actual="$(sha256sum "docs/legal/${doc}.md" | awk '{print $1}')"
  if ! grep -qF "$actual" apps/web-platform/lib/legal/legal-doc-shas.ts; then
    echo "FAIL: legal-doc-shas.ts missing current SHA256 ($actual) for docs/legal/${doc}.md" >&2
    exit 1
  fi
done

echo "KB_SEMANTIC_STAGE3_PROBE_OK"
exit 0
