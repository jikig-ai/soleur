# iron-proxy image provenance (production pin, gate A-5)

Single source of the production pin for the egress credential injector image (ADR-325). Read by
`scripts/iron-proxy-image-mirror.sh` (the mirror and verify engine) and by
`apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` (guards). No production configuration
references this image until PR-3 of #11637: until then that guard test fails if any tracked file
outside its reviewed allowlist names the image or the pin digest.

The digest is authoritative. The tag is what keeps the image in zot (retention, below), so a
re-pin changes the digest and the tag together. The mirror copies the whole upstream image index
unchanged, so the digest is the same at Docker Hub, GHCR and zot.

## Pin

| Field | Value |
|---|---|
| digest | `sha256:727da0cc35a6d73ed2913a38d56c4b9b4476c075149492e4fbf75552e83361ff` |
| upstream_repo | `docker.io/ironsh/iron-proxy` |
| mirror_repo | `jikig-ai/iron-proxy` |
| mirror_tag | `v0.56.0` |

The mirror tag carries a `v` because zot retention (`apps/web-platform/infra/cloud-init-registry.yml`,
`keepTags`) keeps the five most recently pushed `v.*` tags per repository and deletes untagged
images after two hours. The guard test applies zot's first-match policy to this repository and tag.
Keeping more than five versions side by side is a PR-3 question.

## Source

| Item | Value | Label |
|---|---|---|
| Upstream tag | `0.56.0` on Docker Hub (index: linux/amd64, linux/arm64, two build attestation manifests) | measured 2026-12-01 (`crane manifest`) |
| Source repository | `github.com/paradigmxyz/iron-proxy` (Go module `github.com/ironsh/iron-proxy`) | measured |
| Source tag and commit | `v0.56.0` = commit `3d96ce8dd2ca093051b75ccb0c9e5e1db52d1c04` | measured 2026-12-01 (`gh api repos/paradigmxyz/iron-proxy/git/ref/tags/v0.56.0`) |
| Licence at that commit | Apache License 2.0 (`LICENSE` at `v0.56.0`) | measured 2026-12-01 |
| Base image | upstream `Dockerfile.release` is `alpine:latest` plus the release binary. Inside this digest: Alpine 3.24.3, 18 apk packages; eight are GPL-2.0-only (busybox, busybox-binsh, ssl_client, apk-tools, libapk, scanelf, alpine-baselayout, alpine-baselayout-data), musl-utils includes GPL-2.0-or-later, ca-certificates is MPL-2.0 AND MIT, the rest MIT, Apache-2.0 or Zlib. The SBOM asserts no licence for the 90 Go modules in the binary. Every copy stays private (CLO ruling L3) | measured 2026-12-01 (upstream SPDX SBOM attestation, amd64) |
| Attestations | the amd64 SLSA provenance layer (`sha256:cc74434ef425fdd7e38bf6a430b50e947976720e98132931ad83347c2988b962`) carries the upstream release actor's GitHub login and id and the pusher's and head-commit author's names and email addresses; kept unchanged because the digest must stay the pin (CLO ruling R-L7). The arm64 attestation was not read | measured 2026-12-01 |
| Spike measurement | the same digest, measured by the spike (`apps/web-platform/test/infra/egress-injector-spike/iron-proxy-image.provenance.md`) | measured 2026-11-09 |
| Retrieved | 2026-12-01 | measured |

## Copies

| Registry | Reference | Role |
|---|---|---|
| GHCR (private package) | `ghcr.io/<mirror_repo>:<mirror_tag>` | operator-dispatched private copy. Not in zot's restore pin set (`scripts/registry-pull-path-health.sh`) until PR-3, so a zot store loss does not restore it before then |
| zot | `<mirror_repo>:<mirror_tag>` | the production pull path once PR-3 references it (ADR-096) |

Both are written only by `.github/workflows/iron-proxy-image-mirror.yml` in `mirror` mode (jobs
`mirror-ghcr`, then `mirror-zot`), run on main with the operator's go-ahead, and checked by the same
workflow in `verify` mode at least three hours later.

## Signature

From PR-3a0 of #11637 (CTO rulings F22 and F36-F50 in
`knowledge-base/project/specs/feat-credential-broker-pr3a0-11637/decision-challenges.md`):

- The `mirror-ghcr` job, the workflow's only job with `id-token: write`, keyless-signs the index by
  digest at GHCR, only if no signature already verifies. cosign v3.1.1 stores the bundle as an OCI
  referrer and, because GHCR has no referrers API, at the tag `sha256-<hex of the digest>`.
- The `mirror-zot` job copies that signature tag to zot before the image, so zot never holds the image
  tag without its signature tag. zot keeps it under the `sha256-.*` retention rule.
- Every check verifies offline against `apps/web-platform/infra/cosign-trusted-root.json` with exactly
  one of two identities: this workflow on `refs/heads/main` under `jikig-ai/soleur` or `soleur-ai/soleur`
  (ADR-340 transfer), with the GitHub OIDC issuer, repository and ref flags. A signature by any other
  workflow does not verify.
- The copies made on 2026-12-02 (runs 46832329854 and 46861086688) carry no signature. A `verify` run
  fails on them with `reason=unsigned` until the first signing `mirror` run.
- Order after merge: `mirror` (operator go-ahead), then `verify` at least three hours later; both run
  ids are posted on #11637.
- PR-3b must resolve this image only by the pinned digest and verify this signature at build time with
  the same identities (CTO F49). Run ids, the observed digests and the GHCR visibility are posted on #11637 and written
here by PR-3. Dependency review and the AP-012 record:
`knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md`.
