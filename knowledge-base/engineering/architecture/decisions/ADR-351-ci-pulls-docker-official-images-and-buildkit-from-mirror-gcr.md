---
title: "ADR-351 — CI and release builds pull Docker Official Images and BuildKit from mirror.gcr.io, digest-pinned; never anonymous docker.io"
status: active
date: 2026-12-16
plan: knowledge-base/project/plans/2026-12-16-ci-eliminate-unauthenticated-docker-hub-pulls-plan.md
issue: 14288
related: [ADR-299, ADR-325, ADR-096]
---

# ADR-351 — CI and release builds pull Docker Official Images and BuildKit from mirror.gcr.io

## Context

A merge-queue run of the required `web-platform-build` leg failed when the shared GitHub-hosted runner's
egress IP hit Docker Hub's anonymous rate limit while `docker/setup-buildx-action` pulled
`moby/buildkit:buildx-stable-1` (#14288). The same anonymous pulls sat in every setup-buildx step and in the
three `FROM node:24-trixie-slim@sha256:…` lines of `apps/web-platform/Dockerfile`. `web-platform-build` must
stay secret-free for fork PRs, so a Docker Hub credential is not an option.

## Decision

- The node base image is pulled as `mirror.gcr.io/library/node:24-trixie-slim@sha256:<digest>`, and every
  `docker/setup-buildx-action` step keeps the `docker-container` driver with
  `driver-opts: image=mirror.gcr.io/moby/buildkit:vX.Y.Z@sha256:<digest>`. The digests are the ones Docker
  Hub serves for the same tags (measured identical on both registries), so image content is unchanged and
  the mirror is transport only.
- BuildKit is pinned, not floated with `buildx-stable-1`: a new BuildKit can change how layers are produced,
  which forced a multi-GB re-pull and a deploy timeout the last time the builder changed (v0116-1).
- No `docker.io` fallback. If the mirror lacks a new digest, the rotation waits. Rotation is one procedure:
  `knowledge-base/engineering/operations/runbooks/build-image-pin-rotation.md`.
- Enforcement: `plugins/soleur/test/ci-buildx-mirror-pin.test.sh` (unit) and
  `ci-buildx-mirror-pin-live.test.sh` (live, always on) require the one pinned BuildKit image in every
  setup-buildx step; `apps/web-platform/test/dockerfile-pqc-runtime-floor.test.ts` and every pin reader in
  the census require the `mirror.gcr.io/library/` prefix on every external `FROM`.

## Alternatives Considered

Public ECR, a self-hosted `ghcr.io` mirror, a buildkitd `docker.io` mirror config, `driver: docker` for the CI
leg, a floating BuildKit tag, a Docker Hub PAT, and a `docker.io` fallback were each rejected; the reasons
are in the plan's `## Alternative Approaches Considered` table (linked in frontmatter). The self-hosted `ghcr.io`
mirror is the next step if `mirror.gcr.io` ever throttles runner IPs.

## Consequences

- CI and release builds no longer depend on Docker Hub's anonymous quota; they depend on `mirror.gcr.io`,
  which has no published SLA or retention promise for old digests. A mirror outage fails the build loudly
  (re-run), never silently.
- BuildKit joins the manual rotation set (#7288). A BuildKit bump runs
  `apps/web-platform/scripts/buildkit-cache-ab.sh`, because the Dockerfile has no `# syntax=` line.
- `mirror.gcr.io` answers the registry `tags/list` API, so it does not block later Dependabot or Renovate
  automation of these pins.
- Local builds on networks that block `*.gcr.io` need the README's `--build-context` override.
- AP-012 (New vendor checklist): N/A — no account, no credential, no env var, no Soleur-paid vendor; a free
  anonymous mirror of content-addressed images.
