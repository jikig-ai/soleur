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

**The BuildKit pin has one more follower (#14436).** Every iron-proxy recipe records the BuildKit it was built with
(`BUILDKIT_IMAGE` in `apps/web-platform/infra/iron-proxy-build/<tag>.env`), because another BuildKit can change the image
digest. Do not edit an existing recipe in a rotation. After a rotation an unpublished candidate can no longer be
published: it needs a new recipe, as in [iron-proxy-rebuild.md](iron-proxy-rebuild.md). Do not merge a rotation between an
iron-proxy publishing run and the pull request that moves its pin.

## Resolve and confirm a digest (both pins)

Docker Hub is the source of truth for which digest a tag names. The mirror is checked only for
availability: never take a digest from a mirror tag lookup.

```bash
# usage: head_digest <registry-host> <repo> <tag-or-digest>; prints the digest, or nothing on any failure
head_digest() {
  local h="$1" r="$2" ref="$3" auth=()
  if [ "$h" = registry-1.docker.io ]; then
    auth=(-H "Authorization: Bearer $(curl -fsS "https://auth.docker.io/token?service=registry.docker.io&scope=repository:$r:pull" | jq -r .token)")
  fi
  curl -fsSI "${auth[@]}" \
    -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json' \
    "https://$h/v2/$r/manifests/$ref" | tr -d '\r' | awk -F': ' 'tolower($1)=="docker-content-digest"{print $2}'
}
R=library/node; T=24-trixie-slim          # or: R=moby/buildkit; T=vX.Y.Z
D="$(head_digest registry-1.docker.io "$R" "$T")"
[[ "$D" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "STOP: Docker Hub lookup failed (got '$D'); fix the lookup, do not wait"; exit 1; }
M="$(head_digest mirror.gcr.io "$R" "$D")"
if [ "$M" = "$D" ]; then echo "OK $R:$T = $D (on the mirror)"; else echo "NOT-ON-MIRROR $R@$D (mirror printed '$M')"; fi
```

`OK` means the digest is resolved and served by the mirror. `STOP` means the Docker Hub lookup
itself failed (network, rate limit, wrong repo or tag): fix that before reading the mirror result.
`NOT-ON-MIRROR` means the mirror has not cached that digest yet: retry later; it is not a reason to
pin a different digest or to fall back to `docker.io`.

## Rotate the node base digest

1. Resolve the new digest on Docker Hub and confirm it on the mirror (above, `R=library/node`).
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
5. Paste the `OK` line from the resolve block (step 1) in the PR body. It ties the tag to the digest
   on Docker Hub and proves the mirror serves that digest; never confirm with a mirror tag lookup.
6. In the PR body, list the six follower sites with the before and after digests.

## Rotate the BuildKit pin

1. Resolve `moby/buildkit:vX.Y.Z` on Docker Hub and confirm the digest on the mirror (above,
   `R=moby/buildkit`).
2. Edit the `driver-opts: image=` line of every `docker/setup-buildx-action` step. Guard 1 requires
   them identical, so run it as the check rather than grepping for the old digest:
   `bash plugins/soleur/test/ci-buildx-mirror-pin-live.test.sh`.
3. Paste the `OK` line from step 1 in the PR body.
4. Run the cache A/B, because the Dockerfile has no `# syntax=` line and a new BuildKit can change
   how layers are produced. The old image is the `driver-opts: image=` value on `main` (read it from
   `.github/workflows/reusable-release.yml` before your edit):
   `bash apps/web-platform/scripts/buildkit-cache-ab.sh --buildkit-control <old image> --buildkit-treatment <new image>`.
   Paste its output in the PR body. Exit 0 (`VERDICT: PASS`): ship. Exit 1 (`VERDICT: FAIL`, the new
   BuildKit misses the release cache): do not ship the bump; keep the current pin and record the
   result on #7288. Exit 2 (`VERDICT: INCONCLUSIVE`): re-run once; if it repeats, treat it as FAIL.
   Exit 3: the tool itself failed; fix the reported error and re-run.

## When the mirror fails

Read the HTTP status in the failed `Set up Docker Buildx` step or `load metadata for mirror.gcr.io/...`
line:

- **5xx, timeout, connection error:** a mirror outage. Re-run the job.
- **404 / `MANIFEST_UNKNOWN` for the pinned digest:** the mirror has evicted it (it is a cache with
  no retention promise, and an old pin is requested rarely). Re-running will not fix this. Run the
  resolve block for the current tag and rotate to the digest it reports `OK` for, with the
  procedure above. If it reports `NOT-ON-MIRROR`, nothing on the mirror can be pinned yet: retry
  later, never pin from `docker.io`.

Do not add a `docker.io` fallback: it brings back the anonymous rate limit this pin exists to avoid,
and a fallback cannot be observed. If the mirror ever throttles runner IPs for good, the next step
is the existing self-mirror path (ADR-351, Alternatives).
