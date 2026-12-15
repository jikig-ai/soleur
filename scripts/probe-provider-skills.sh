#!/usr/bin/env bash
# probe-provider-skills.sh — fast (<2s), offline, read-only discoverability probe
# verifying multi-provider external skill pack invariants (#14052, ADR-347).
# Prints PROVIDER_SKILLS_PROBE_OK on success.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# PROVIDER_SKILLS_PROBE_LOCK lets the Guard 2 tests point the probe at a temp lockfile.
LOCK_FILE="${PROVIDER_SKILLS_PROBE_LOCK:-${REPO_ROOT}/plugins/soleur/providers.lock.json}"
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
if (!ids.includes("cloudflare") || !ids.includes("aws-core") || !ids.includes("google-cloud") || !ids.includes("azure") || !ids.includes("terraform") || !ids.includes("vercel")) {
  throw new Error(`expected cloudflare, aws-core, google-cloud, azure, terraform and vercel in providers.lock.json, got: ${ids.join(",")}`);
}
EOF

grep -Fq 'isReadOnlyProviderPath' "$SANDBOX_HOOK" \
  || { echo "PROVIDER_SKILLS_PROBE_FAIL reason=missing_sandbox_hook_guard path=$SANDBOX_HOOK"; exit 1; }
grep -Fq 'isReadOnlyProviderPath' "$PERM_CALLBACK" \
  || { echo "PROVIDER_SKILLS_PROBE_FAIL reason=missing_permission_callback_guard path=$PERM_CALLBACK"; exit 1; }
grep -Fq '!_plugin-vendored/scripts/sync-providers.mjs' "$DOCKERIGNORE" \
  || { echo "PROVIDER_SKILLS_PROBE_FAIL reason=missing_dockerignore_bang path=$DOCKERIGNORE"; exit 1; }
grep -Fq '/usr/local/share/soleur/providers' "$DOCKERFILE" \
  || { echo "PROVIDER_SKILLS_PROBE_FAIL reason=missing_dockerfile_bake path=$DOCKERFILE"; exit 1; }

echo "PROVIDER_SKILLS_PROBE_OK"
