# iron-proxy image provenance (production pin, gate A-5)

Single source of the production pin for the egress credential injector image (ADR-325). Read by
`scripts/iron-proxy-image-mirror.sh` (the mirror and verify engine) and by
`apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` (guards). No production configuration
references this image until PR-3 of #11637; that guard test fails if any does.

The digest is authoritative; the tag is documentary. The mirror copies the whole upstream image
index unchanged, so the digest is the same at Docker Hub, GHCR and zot.

## Pin

| Field | Value |
|---|---|
| digest | `sha256:727da0cc35a6d73ed2913a38d56c4b9b4476c075149492e4fbf75552e83361ff` |
| upstream_repo | `docker.io/ironsh/iron-proxy` |
| mirror_repo | `jikig-ai/iron-proxy` |
| mirror_tag | `v0.56.0` |

The mirror tag carries a `v` because zot retention (`apps/web-platform/infra/cloud-init-registry.yml`,
`keepTags`) keeps `v.*` tags and deletes untagged images after two hours.

## Source

| Item | Value | Label |
|---|---|---|
| Upstream tag | `0.56.0` on Docker Hub (index: linux/amd64, linux/arm64, two build attestation manifests) | measured 2026-12-01 (`crane manifest`) |
| Source repository | `github.com/paradigmxyz/iron-proxy` (Go module `github.com/ironsh/iron-proxy`) | measured |
| Source tag and commit | `v0.56.0` = commit `3d96ce8dd2ca093051b75ccb0c9e5e1db52d1c04` | measured 2026-12-01 (`gh api repos/paradigmxyz/iron-proxy/git/ref/tags/v0.56.0`) |
| Licence at that commit | Apache License 2.0 (`LICENSE` at `v0.56.0`) | measured 2026-12-01 |
| Base image | upstream `Dockerfile.release` is `alpine:latest` plus the release binary; the Alpine layer frozen inside this digest carries packages under other licences (GPL-2.0 BusyBox among them), so every copy stays private | read from file |
| Spike measurement | the same digest, measured by the spike (`apps/web-platform/test/infra/egress-injector-spike/iron-proxy-image.provenance.md`) | measured 2026-11-09 |
| Retrieved | 2026-12-01 | measured |

## Copies

| Registry | Reference | Role |
|---|---|---|
| GHCR (private package) | `ghcr.io/jikig-ai/iron-proxy:v0.56.0` | zot's restore source (ADR-169) |
| zot | `jikig-ai/iron-proxy:v0.56.0` | the production pull path (ADR-096) |

Both are written only by `.github/workflows/iron-proxy-image-mirror.yml` in `mirror` mode, run on
main with the operator's go-ahead, and checked by the same workflow in `verify` mode at least three
hours later. Run ids, the observed digests and the GHCR visibility are posted on #11637 and written
here by PR-3. Dependency review and the AP-012 record:
`knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md`.
