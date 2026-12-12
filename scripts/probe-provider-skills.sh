#!/usr/bin/env bash
# probe-provider-skills.sh — fast (<2s), offline, read-only discoverability probe
# verifying multi-provider external skill pack invariants (#14052, ADR-346).
# Prints PROVIDER_SKILLS_PROBE_OK on success.

set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
LOCK_FILE="${REPO_ROOT}/plugins/soleur/providers.lock.json"
HYDRATOR="${REPO_ROOT}/plugins/soleur/scripts/sync-providers.mjs"
SKILL_FILE="${REPO_ROOT}/plugins/soleur/skills/provider-skills/SKILL.md"
SANDBOX_HOOK="${REPO_ROOT}/apps/web-platform/server/sandbox-hook.ts"
PERM_CALLBACK="${REPO_ROOT}/apps/web-platform/server/permission-callback.ts"
DOCKERFILE="${REPO_ROOT}/apps/web-platform/Dockerfile"
DOCKERIGNORE="${REPO_ROOT}/apps/web-platform/.dockerignore"

for f in "$LOCK_FILE" "$HYDRATOR" "$SKILL_FILE" "$SANDBOX_HOOK" "$PERM_CALLBACK" "$DOCKERFILE" "$DOCKERIGNORE"; do
  if [[ ! -f "$f" ]]; then
    echo "PROVIDER_SKILLS_PROBE_FAIL reason=missing_file path=$f"
    exit 1
  fi
done

node --input-type=module - "$LOCK_FILE" "$HYDRATOR" <<'EOF'
import { readFileSync } from "node:fs";
import { pathToFileURL } from "node:url";

const [lockPath, hydratorPath] = process.argv.slice(2);
const { validateLockfile } = await import(pathToFileURL(hydratorPath).href);
const lock = validateLockfile(JSON.parse(readFileSync(lockPath, "utf8")));
const ids = lock.providers.map((p) => p.id);
if (!ids.includes("cloudflare") || !ids.includes("aws-core")) {
  throw new Error(`expected cloudflare and aws-core in providers.lock.json, got: ${ids.join(",")}`);
}
EOF

grep -q 'isReadOnlyProviderPath' "$SANDBOX_HOOK"
grep -q 'isReadOnlyProviderPath' "$PERM_CALLBACK"
grep -q '!_plugin-vendored/scripts/sync-providers.mjs' "$DOCKERIGNORE"
grep -q '/usr/local/share/soleur/providers' "$DOCKERFILE"

echo "PROVIDER_SKILLS_PROBE_OK"
