---
title: "ADR-351 — CI and release builds pull Docker Official Images and BuildKit from mirror.gcr.io, digest-pinned; never anonymous docker.io"
status: active
date: 2026-12-16
plan: knowledge-base/project/plans/archive/20261217-092748-2026-12-16-ci-eliminate-unauthenticated-docker-hub-pulls-plan.md
issue: 14288
related: [ADR-299, ADR-325, ADR-096]
---

# ADR-351 — CI and release builds pull Docker Official Images and BuildKit from mirror.gcr.io

## Context

A merge-queue run of the required `web-platform-build` leg failed when the shared GitHub-hosted runner's
egress IP hit a Docker Hub per-IP throttle (`toomanyrequests`; the message names failed login attempts,
though the runner sent no credential) while `docker/setup-buildx-action` pulled
`moby/buildkit:buildx-stable-1` (#14288). The same anonymous pulls sat in every setup-buildx step and in the
three `FROM node:24-trixie-slim@sha256:…` lines of `apps/web-platform/Dockerfile`. `web-platform-build` must
stay secret-free for fork PRs, so a Docker Hub credential is not an option.

## Decision

- The node base image is pulled as `mirror.gcr.io/library/node:24-trixie-slim@sha256:<digest>`, and every
  `docker/setup-buildx-action` step keeps the `docker-container` driver with
  `driver-opts: image=mirror.gcr.io/moby/buildkit:vX.Y.Z@sha256:<digest>`. The digests are the ones Docker
  Hub serves for the same tags (measured identical on both registries), so image content is unchanged and
  the mirror is transport only.
- BuildKit is pinned, not floated with `buildx-stable-1`. A builder change that alters layer digests forces a
  cold release cache and a multi-GB host re-pull; the last such event (v0116-1) was a builder **driver** switch
  (`docker` to `docker-container`), and a BuildKit version bump can do the same, so a bump is now a reviewed
  rotation with a cache A/B instead of a silent float. The pin equals what `buildx-stable-1` served when this
  was written (both `sha256:806a47f6…`, measured 2026-12-17), so adopting it changes no builder.
- No `docker.io` fallback. If the mirror lacks a new digest, the rotation waits; if it evicts the pinned
  digest (HTTP 404), the runbook rotates. Rotation is one procedure:
  `knowledge-base/engineering/operations/runbooks/build-image-pin-rotation.md`.
- Enforcement: `plugins/soleur/test/ci-buildx-mirror-pin.test.sh` (unit) and
  `ci-buildx-mirror-pin-live.test.sh` (live, always on) require the one pinned BuildKit image in every
  setup-buildx step; `apps/web-platform/test/dockerfile-pqc-runtime-floor.test.ts` and every pin reader in
  the census require the `mirror.gcr.io/library/` prefix on every external `FROM`.

## Alternatives Considered

| Alternative | Why rejected |
|---|---|
| Docker Hub PAT | `web-platform-build` must stay secret-free for fork PRs. |
| `docker.io` fallback | Brings back the anonymous rate limit, and which registry served a build cannot be observed. |
| Floating `buildx-stable-1` | An unreviewed builder change can cold the release cache (see Decision). |
| `driver: docker` for the CI leg | Removes one pull but drifts from the release's pinned builder, and the leg still needs the mirror for the node base. |
| buildkitd `docker.io` mirror config | A silent fallback: logs still say `docker.io`, so the fix is unobservable, and it misses local builds and helper `docker run`s. |
| Public ECR | In-repo evidence of ECR throttling shared runner IPs, and no official `moby/buildkit` there, so two registries would be needed. |
| Self-mirror into GHCR or zot | A new mirror workflow, a public package for fork PRs and one more rotation site, to fix what a free mirror fixes. zot (ADR-096) and private GHCR are pulled with credentials (`iron-proxy-image-mirror.yml` reaches zot through a tunnel with Doppler pull tokens), which the secret-free fork-PR leg cannot use; a self-mirror for these images would need a registry runners can pull anonymously. |

If `mirror.gcr.io` ever throttles runner IPs for good, the next step is that anonymous self-mirror, built
the way `iron-proxy-image-mirror.yml` mirrors iron-proxy (ADR-325). The full comparison is in the plan
linked in frontmatter.

## Consequences

- CI and release builds no longer depend on Docker Hub's anonymous quota; they depend on `mirror.gcr.io`,
  which has no published SLA and evicts images that are no longer requested. A mirror outage (5xx) fails
  the build loudly and a re-run fixes it; an evicted pin (404) fails every build until it is rotated, which
  the runbook's "When the mirror fails" section handles.
- BuildKit joins the manual rotation set (#7288). A BuildKit bump runs
  `apps/web-platform/scripts/buildkit-cache-ab.sh`, because the Dockerfile has no `# syntax=` line.
- `mirror.gcr.io` answers the registry `tags/list` API (HTTP 200 for `moby/buildkit`, measured 2026-12-17),
  so it does not block later Dependabot or Renovate automation of these pins.
- Local builds on networks that block `*.gcr.io` need the README's `--build-context` override.
- AP-012 (New vendor checklist): N/A — no account, no credential, no env var, no Soleur-paid vendor; a free
  anonymous mirror of content-addressed images.
