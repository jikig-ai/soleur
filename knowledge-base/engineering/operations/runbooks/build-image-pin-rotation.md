---
category: infrastructure
tags: [docker, digest, buildkit, rotation, runbook]
date: 2026-12-16
---

# Build Image Pin Rotation

**Issue:** #14288 (why these pulls come from `mirror.gcr.io`), #7288 (digest rotation)
**Decision:** ADR-351 (CI pulls Docker Official Images and BuildKit from mirror.gcr.io)

The web-platform build pulls two images by digest, both from `mirror.gcr.io` and never from
anonymous Docker Hub:

| Pin | Where | Guard |
|---|---|---|
| Node base `mirror.gcr.io/library/node:24-trixie-slim@sha256:<digest>` | 6 follower sites (below) | `dockerfile-pqc-runtime-floor.test.ts` and the census suites |
| BuildKit `mirror.gcr.io/moby/buildkit:vX.Y.Z@sha256:<digest>` | the `driver-opts: image=` line of every `docker/setup-buildx-action` step | `plugins/soleur/test/ci-buildx-mirror-pin.test.sh` (unit) and `ci-buildx-mirror-pin-live.test.sh` (live) |

The digest decides the image; the tag in `name:tag@digest` is informational and nothing offline
checks it. Steps 1 and 5 below are how the tag and the digest are kept in agreement.

Never fall back to `docker.io`. If a new digest is not on the mirror yet, wait and retry later.

## Resolve and confirm a digest (both pins)

Docker Hub is the source of truth for which digest a tag names. The mirror is checked only for
availability: never take a digest from a mirror tag lookup.

```bash
# usage: head_digest <registry-host> <repo> <tag-or-digest>
head_digest() {
  local h="$1" r="$2" ref="$3" auth=()
  if [ "$h" = registry-1.docker.io ]; then
    auth=(-H "Authorization: Bearer $(curl -fsS "https://auth.docker.io/token?service=registry.docker.io&scope=repository:$r:pull" | jq -r .token)")
  fi
  curl -fsSI "${auth[@]}" \
    -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json' \
    "https://$h/v2/$r/manifests/$ref" | tr -d '\r' | awk -F': ' 'tolower($1)=="docker-content-digest"{print $2}'
}
D="$(head_digest registry-1.docker.io library/node 24-trixie-slim)"   # or: moby/buildkit vX.Y.Z
head_digest mirror.gcr.io library/node "$D"                            # must print the same $D
```

The second command must print the same digest. If it prints nothing, the mirror does not have it
yet: wait.

## Rotate the node base digest

1. Resolve the new digest on Docker Hub and confirm it on the mirror (above).
2. Edit every follower, finding each one by its content anchor:
   - the 3 `FROM mirror.gcr.io/library/node:` lines in `apps/web-platform/Dockerfile`;
   - the `IMG=` default in `apps/web-platform/scripts/sandbox-canary-verify-in-image.sh`;
   - the `IMG=` default in `apps/web-platform/scripts/plugin-root-propagation-verify-in-image.sh`;
   - `PINNED_IMAGE=` in `plugins/soleur/skills/community/test/community-argv.test.sh`.
3. Run the census suites:
   - `npx vitest run test/dockerfile-pqc-runtime-floor.test.ts test/infra/iron-proxy-image-pin.test.ts test/c4-likec4-version-pin.test.ts` (from `apps/web-platform/`);
   - `bash apps/web-platform/scripts/lib/in-image-copy-src.test.sh`;
   - `bash plugins/soleur/skills/community/test/community-argv.test.sh`.
4. No cache A/B: a node rotation invalidates the base layer by design.
5. Confirm tag and digest agree: `docker buildx imagetools inspect mirror.gcr.io/library/node:24-trixie-slim`
   reports the new digest. Paste the output in the PR body.
6. In the PR body, list the six follower sites with the before and after digests.

## Rotate the BuildKit pin

1. Resolve `moby/buildkit:vX.Y.Z` on Docker Hub and confirm the digest on the mirror (above).
2. Edit the `driver-opts: image=` line of every `docker/setup-buildx-action` step. Guard 1 requires
   them identical, so run it as the check rather than grepping for the old digest:
   `bash plugins/soleur/test/ci-buildx-mirror-pin-live.test.sh`.
3. Confirm tag and digest agree: `docker buildx imagetools inspect mirror.gcr.io/moby/buildkit:vX.Y.Z`
   reports the pinned digest. Paste the output in the PR body.
4. Run the cache A/B, because the Dockerfile has no `# syntax=` line and a new BuildKit can change
   how layers are produced (the v0116-1 re-pull):
   `bash apps/web-platform/scripts/buildkit-cache-ab.sh --buildkit-control <old image> --buildkit-treatment <new image>`.
   Paste its output in the PR body.

## When the mirror is down

A failed `Set up Docker Buildx` step or a failed `load metadata for mirror.gcr.io/...` line is a
mirror outage. Re-run the job. Do not add a `docker.io` fallback: it brings back the anonymous rate
limit this pin exists to avoid, and a fallback cannot be observed. If the mirror ever throttles
runner IPs for good, the next step is a self-hosted `ghcr.io` mirror (ADR-351, Alternatives).
