# iron-proxy image provenance (production pin, gate A-5)

Single source of the production pin for the egress credential injector image (ADR-325). Read by
`scripts/iron-proxy-image-mirror.sh` (the mirror and verify engine) and by
`apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` (guards). PR-3b2 of #11637 (CTO R17,
CLO L13) adds the first production reference: `apps/web-platform/infra/fetch-iron-proxy-binary.sh`
names the digest and the binary sha256, and the Dockerfile re-checks the sha256 (section "Injector
binary (PR-3b2)" below). The guard test fails if any other tracked file outside its reviewed
allowlist names the image, the pin digest or the binary sha256.

The digest is authoritative. The tag is what keeps the image in zot (retention, below), so a
re-pin changes the digest and the tag together.

The pin is our own build of an unmodified upstream commit (#14436). Its recipe is the file of the same tag
under `apps/web-platform/infra/iron-proxy-build/`. Anyone can rebuild it and reach the same binary, and with the
recipe's BuildKit the same index digest. The image is not on Docker Hub. `candidate` names the recipe under
`apps/web-platform/infra/iron-proxy-build/` that `mode=mirror` publishes, or `none`; publishing never moves
the pin. `upstream_reviewed` is the newest upstream release that was read and judged; the daily watcher
fails when an unreviewed one gets too old. How to change either row:
`knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md`.

## Pin

| Field | Value |
|---|---|
| digest | `sha256:1b36447abeabed5496f6e6766024bbfe48b919fb35d129680a6a3e4070f3e00a` |
| mirror_repo | `jikig-ai/iron-proxy` |
| mirror_tag | `v0.67.0-soleur.1` |
| candidate | `none` |
| upstream_reviewed | `v0.67.0` |

The mirror tag carries a `v` because zot retention (`apps/web-platform/infra/cloud-init-registry.yml`,
`keepTags`) keeps the five most recently pushed `v.*` tags per repository and deletes untagged
images after two hours. The guard test applies zot's first-match policy to this repository and tag.
Keeping more than five versions side by side is a PR-3 question.

### Previous pin

Our own build `v0.65.0-soleur.1`, the pin until the pull request that moves it to `v0.67.0-soleur.1` (#14436). The rows have other
names because every reader wants exactly one row per field. The way back to it is "Undo" in the runbook above
("4. Move the pin"): `v0.65.0-soleur.1` is built from upstream before v0.66.0, so it may never be live with `FLAG_CREDENTIAL_BROKER` on.

| Previous field | Value |
|---|---|
| previous_digest | `sha256:cb10f1e952dfcf602a14f051fc3b49506d57eb05ba4395f5956e77851b099eec` |
| previous_tag | `v0.65.0-soleur.1` |
| previous_binary_sha256 | `bbb2bf42d865da33247276affc28f525f15060d61a1d1f195aa4f27b07257dc1` |

#### Earlier pin: v0.56.0 (upstream's own image, history)

The pin until PR #14883 (#14436). On 2026-12-30 (#14829, item 3) the owner decided to delete the v0.56.0 copies at GHCR and zot once `v0.67.0-soleur.1` is live and checked, on a typed go that names the copies.

| Historical field | Value |
|---|---|
| digest (v0.56.0) | `sha256:727da0cc35a6d73ed2913a38d56c4b9b4476c075149492e4fbf75552e83361ff` |
| tag (v0.56.0) | `v0.56.0` |
| binary_sha256 (v0.56.0) | `ffc438b55c104b896a918dca74fb8b016d0b5e84bf12349586d50e07ea5c9b1f` |
| upstream_image (v0.56.0) | Docker Hub `ironsh/iron-proxy`, copied whole, so the digest was the same there, at GHCR and at zot |

## Source

| Item | Value | Label |
|---|---|---|
| Source repository and commit | `github.com/paradigmxyz/iron-proxy` (Go module `github.com/ironsh/iron-proxy`) at `8c03328e7be5884f43b12afd72e83c7114ba8100` (tag `v0.67.0`), unmodified | from the recipe; `scripts/iron-proxy-build.sh` checks that the commit is on upstream's main and after the tag |
| Index | one `linux/amd64` image, `sha256:b5c496bea12bad284036ad0f8203e15b7d904f3110a280fe16ce01ad873605b4`, and no build attestation | measured 2027-01-01 (rebuilt from the recipe) |
| Licence at that commit | Apache License 2.0; the `LICENSE` file is in the image | measured 2026-12-30 |
| Base image | `gcr.io/distroless/static-debian13:nonroot` by digest: base-files, ca-certificates, media-types, netbase, tzdata and tzdata-legacy, some under GPL-2.0 or MPL-2.0. No shell, no package manager. Every copy stays private (CLO ruling L3) | measured 2027-01-01 |
| Linked Go modules | their licences are listed in `knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md` | measured 2027-01-01 |

### Source of the previous pin (v0.65.0-soleur.1)

| Item | Value | Label |
|---|---|---|
| Source repository and commit | `github.com/paradigmxyz/iron-proxy` (Go module `github.com/ironsh/iron-proxy`) at `aa1d2c01e931209b533f764acf0dc306b1143f90`, three commits after `v0.65.0`, unmodified | from the recipe; `scripts/iron-proxy-build.sh` checks that the commit is on upstream's main and after the tag |
| Index | one `linux/amd64` image, `sha256:980ad0991b8204797385e7202e3e698b1155c88aa0056cdafaf0fb267f8639d2`, and no build attestation | measured 2026-12-28 (rebuilt from the recipe) |
| Licence at that commit | Apache License 2.0; the `LICENSE` file is in the image | measured 2026-12-27 |
| Base image | `gcr.io/distroless/static-debian13:nonroot` by digest: base-files, ca-certificates, media-types, netbase, tzdata and tzdata-legacy, some under GPL-2.0 or MPL-2.0. No shell, no package manager. Every copy stays private (CLO ruling L3) | measured 2026-12-27 |
| Linked Go modules | their licences are listed in `knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md` | measured 2026-12-28 |

### Source of v0.56.0 (history)

| Item | Value | Label |
|---|---|---|
| Upstream tag | `0.56.0` on Docker Hub (index: linux/amd64, linux/arm64, two build attestation manifests) | measured 2026-12-01 (`crane manifest`) |
| Source repository | `github.com/paradigmxyz/iron-proxy` (Go module `github.com/ironsh/iron-proxy`) | measured |
| Source tag and commit | `v0.56.0` = commit `3d96ce8dd2ca093051b75ccb0c9e5e1db52d1c04` | measured 2026-12-01 (`gh api repos/paradigmxyz/iron-proxy/git/ref/tags/v0.56.0`) |
| Licence at that commit | Apache License 2.0 (`LICENSE` at `v0.56.0`) | measured 2026-12-01 |
| Base image | upstream `Dockerfile.release` is `alpine:latest` plus the release binary. Inside this digest: Alpine 3.24.3, 18 apk packages; eight are GPL-2.0-only (busybox, busybox-binsh, ssl_client, apk-tools, libapk, scanelf, alpine-baselayout, alpine-baselayout-data), musl-utils includes GPL-2.0-or-later, ca-certificates is MPL-2.0 AND MIT, the rest MIT, Apache-2.0 or Zlib. The SBOM asserts no licence for the 90 Go modules in the binary. Every copy stays private (CLO ruling L3) | measured 2026-12-01 (upstream SPDX SBOM attestation, amd64) |
| Attestations | the amd64 SLSA provenance layer (`sha256:cc74434ef425fdd7e38bf6a430b50e947976720e98132931ad83347c2988b962`) carries the upstream release actor's GitHub login and id and the pusher's and head-commit author's names and email addresses; kept unchanged because the digest must stay the pin (CLO ruling R-L7). The arm64 attestation was not read | measured 2026-12-01 |
| Spike measurement | the same digest, measured by the retired spike (`knowledge-base/project/specs/archive/20261110-211546-feat-agent-runtime-sandbox-eval/injector-spike-results.md`) | measured 2026-11-09 |
| Retrieved | 2026-12-01 | measured |

## Copies

| Registry | Reference | Role |
|---|---|---|
| GHCR (private package) | `ghcr.io/<mirror_repo>:<mirror_tag>` | operator-dispatched private copy; since PR-3b2, the release build's source: `fetch-iron-proxy-binary.sh --mode release` reads it by digest before every web-platform release (CTO R17) |
| zot | `<mirror_repo>:<mirror_tag>` | mirrored and verified; no host pulls it (the binary reaches production inside the app image, CTO R17). Not in zot's restore pin set (`scripts/registry-pull-path-health.sh`), by the CTO's 2026-12-10 AC-L8 ruling: the binary is restored inside `soleur-web-platform`, which is in that set, and a guard test fails if any host path starts pulling this image |

Both are written only by `.github/workflows/iron-proxy-image-mirror.yml` in `mirror` mode, run on main
with the operator's go-ahead: `approve` waits for the operator's click, `publish-ghcr` builds and pushes,
`sign-ghcr` signs, `mirror-zot` copies to zot. At least three hours later `verify-candidate` checks a new
image; `verify` checks the pin. `mirror` publishes only the candidate, so with `candidate` at `none` no mode writes the pin
again; a lost copy is restored with the runbook above.

## Signature

From PR-3a0 of #11637 (CTO rulings F22 and F36-F50 in
`knowledge-base/project/specs/feat-credential-broker-pr3a0-11637/decision-challenges.md`):

- The `sign-ghcr` job (`mirror-ghcr` until #14436), the workflow's only job with `id-token: write`,
  keyless-signs the index by digest at GHCR, only if no signature already verifies. It builds nothing. cosign v3.1.1 stores the bundle as an OCI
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
  > **From the merge of PR #14790 (#14436):** `mirror` publishes the candidate, so the check at least three hours later is
  > `verify-candidate`. `verify` reads only the pin, so it proves nothing about a newly published image until the pin names it.
  > The recorded runs for the v0.56.0 pin stand.
- PR-3b must resolve this image only by the pinned digest and verify this signature at build time with
  the same identities (CTO F49). Run ids, the observed digests and the GHCR visibility are posted on #11637 and written
here by PR-3. Dependency review and the AP-012 record:
`knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md`.

## Publishing record of the current pin (#14436; CLO condition N2)

Pending publishing (`mode=mirror`, not before 2027-01-02 06:31 UTC and after the owner's typed go naming the digest) and `mode=verify-candidate` at least three hours later. Run ids, observed digests, signatures, scan counts and GHCR visibility are written here before the CLO whole-PR read and before this pull request leaves draft.

### Publishing record of the previous pin (v0.65.0-soleur.1, #14436; CLO condition M2)

Read on 2026-12-29 from the GitHub Actions API and the job logs. Both runs are
`.github/workflows/iron-proxy-image-mirror.yml` by `workflow_dispatch` on `main`. The owner's typed go named the
digest before the first one, and the owner approved its waiting job.

| Item | mirror [52495373986](https://github.com/jikig-ai/soleur/actions/runs/52495373986) | verify-candidate [52559541572](https://github.com/jikig-ai/soleur/actions/runs/52559541572) |
|---|---|---|
| jobs | `approve`, `publish-ghcr`, `sign-ghcr`, `mirror-zot` success; `rehearse`, `verify` skipped | `verify` success; the others skipped |
| head SHA | `614dd778500d2455fe104c55bcb6cd2b665fbbea` | `31f3b304600ec3bf42c59f5b04fff0558075f162` |
| created / completed (UTC) | 2026-12-29 09:53:31 / 10:03:27 | 2026-12-29 16:05:21 / 16:06:27 |
| digest at GHCR and at zot | `sha256:cb10f1e952dfcf602a14f051fc3b49506d57eb05ba4395f5956e77851b099eec` (`previous_digest`) at both, `children=ok platforms=1 attestations=0` | same |
| binary sha256 | `bbb2bf42d865da33247276affc28f525f15060d61a1d1f195aa4f27b07257dc1` (`previous_binary_sha256`), built in the run from the recipe (`digest=checked`) | not read by this mode |
| signature | `pair=jikig-ai/soleur` at both; signature tag digest `sha256:c26873bd4df883d98d7d2b8c58ccff4094bec5d07fc047838730248c89051b85`, copied to zot before the image | `pair=jikig-ai/soleur` at both; the tag digest is not re-read |
| `DONE` line | `mode=mirror-zot targets=2 signed=2 unsigned_refused=0` | `mode=verify-candidate targets=2 signed=2 unsigned_refused=0` |
| scan | `total=0` | not run by this mode |
| GHCR visibility | `private` before the push and after it | `private` |

- **Gap:** 6 h 01 min from the end of the first run to the start of the second. M2 asks for at least three hours.
- **zot was not rebuilt in between or since (read 2026-12-29):** the two `apply-web-platform-infra.yml` runs created since
  10:00Z that day (52526693917 and 52554348045) skipped every registry replace, recut, restore and migrate job.

### A-5 record of v0.56.0 (PR-3b2 of #11637; CLO L4, history)

The signed mirror and the verify runs of record for `v0.56.0`. "Pin digest" here means
`sha256:727da0cc35a6d73ed2913a38d56c4b9b4476c075149492e4fbf75552e83361ff` and "pin hex" means
`727da0cc35a6d73ed2913a38d56c4b9b4476c075149492e4fbf75552e83361ff`. Read on 2026-12-10 from the GitHub Actions API
(`gh api repos/jikig-ai/soleur/actions/runs/<id>` and `.../jobs`) and the run logs (`gh run view <id> --log`).
All three ran `.github/workflows/iron-proxy-image-mirror.yml` by `workflow_dispatch` on `main`.

| Field | mirror 47706845678 | verify 47725888587 | verify 47901194358 |
|---|---|---|---|
| mode and jobs | `mirror`: `mirror-ghcr` success (21:55:21Z-21:55:58Z), `mirror-zot` success (21:56:02Z-21:57:12Z); `rehearse`, `verify` skipped | `verify`: `verify` success (00:58:18Z-00:59:29Z); others skipped | `verify`: `verify` success (19:35:06Z-19:36:33Z); others skipped |
| ref and head SHA | `refs/heads/main` at `5c3dac9fdcfe8f8585b67ba19bf2f248cad35c07` | `refs/heads/main` at `ca9b0313efb618718a70a4a0ed88b5fdaa43d717` | `refs/heads/main` at `9e3eac9b4c2b95191bfa52ccafcb4edeb2095ea4` |
| created / started / completed (UTC) | 2026-12-06 21:55:16 / 21:55:16 / 21:57:13 | 2026-12-07 00:58:13 / 00:58:13 / 00:59:30 | 2026-12-07 19:35:02 / 19:35:02 / 19:36:34 |
| conclusion | success | success | success |
| digest at GHCR, children | `ghcr.io/jikig-ai/iron-proxy:v0.56.0` = pin digest, `children=ok platforms=2 attestations=2` | same | same |
| digest at zot, children | `127.0.0.1:5000/jikig-ai/iron-proxy:v0.56.0` = pin digest, `children=ok platforms=2 attestations=2` | same | same |
| signature tag digest | `ghcr.io/jikig-ai/iron-proxy:sha256-<pin hex>` = `sha256:ab03bdaa10bd31e71e43c792f55475f6069e3c608dbe69876297880d95729188`, copied to zot before the image | not re-read by verify mode | not re-read by verify mode |
| `DONE` line | `mode=mirror-ghcr targets=1 signed=1 unsigned_refused=0`; `mode=mirror-zot targets=2 signed=2 unsigned_refused=0` | `mode=verify targets=2 signed=2 unsigned_refused=0` | `mode=verify targets=2 signed=2 unsigned_refused=0` |
| identity pair | `pair=jikig-ai/soleur` at GHCR and zot | `pair=jikig-ai/soleur` at GHCR and zot | `pair=jikig-ai/soleur` at GHCR and zot |
| GHCR visibility, with phase | `private` at `phase=before-push`, then `private` after the push and before zot | `private` | `private` (read with the workflow `github.token`, `packages: read`) |

- **Mirror-to-verify gaps:** 47706845678 completed 2026-12-06 21:57:13Z; 47725888587 started 2026-12-07
  00:58:13Z (3 h 01 min later, at least the three hours obligation 1 asks); 47901194358 started 2026-12-07
  19:35:02Z (21 h 38 min later).
- **No zot recut or replace since the mirror (measured 2026-12-10 22:52Z):** of the 36
  `apply-web-platform-infra.yml` runs created since 2026-12-06 21:00Z (`gh run list --workflow
  apply-web-platform-infra.yml --created '>=2026-12-06T21:00:00Z' --limit 200`; 28 `push`, 8
  `workflow_dispatch`), none ran `registry_host_replace`, `registry_luks_recut`, `registry_store_restore` or
  `registry_region_migrate` (`gh api repos/jikig-ai/soleur/actions/runs/<id>/jobs`: each such job concluded
  `skipped`). So verify 47901194358 is newer than the last zot recut or replace, and no new verify dispatch is
  owed (CLO L4).

## Injector binary (PR-3b2 of #11637; CTO R17, CLO L13; moved by #14436)

| Field | Value |
|---|---|
| binary_sha256 | `6c3c20c99702fbcfdecf7972dca7b1ee7e0a1fbb5c647b7ff24a148b16b72dff` |
| member | `usr/local/bin/iron-proxy` of the pin digest's one `linux/amd64` child (its digest is in "Source" above) |
| file | ELF 64-bit x86-64, statically linked Go binary, 51478688 bytes |

**How the sha256 was derived.** It is the `BINARY_SHA256` of the recipe (`v0.67.0-soleur.1`), which was computed on one machine
and reached again by a GitHub-hosted runner (rehearse runs 52821235754 and 53119140110). `scripts/iron-proxy-build.sh` builds the recipe and
stops when the binary differs. It compares the index too, but only when the running BuildKit is the recipe's. The measure
workflow's test mode (`fetch-iron-proxy-binary.sh --mode test`) does exactly that on every change to the chain, and reads
no registry copy. Release mode reads the signed copy at GHCR, takes the member above out of it, and
refuses any other bytes; the Dockerfile's `egress-injector-verified` stage checks the sha256 again. What a
re-pin changes is listed in the runbook ("2. Prepare the re-pin"), and the image-pin test holds the copies of the pin equal.

### How the previous pin's sha256 was derived (v0.65.0-soleur.1)

The file was 52732064 bytes, `BINARY_SHA256` = `bbb2bf42d865da33247276affc28f525f15060d61a1d1f195aa4f27b07257dc1`, computed on one machine
from `apps/web-platform/infra/iron-proxy-build/v0.65.0-soleur.1.env` and reached again by a GitHub-hosted runner (rehearse run 52202035801).

### How v0.56.0's sha256 was derived (history)

"Pin digest" in this section means `sha256:727da0cc35a6d73ed2913a38d56c4b9b4476c075149492e4fbf75552e83361ff`. The file was 53481632 bytes. On 2026-12-10, 22:42Z, from the cosign-verified GHCR copy, whose `linux/amd64` child was
`sha256:893277e7acf4a726bebeeddcdd05a32f6f45c699056b4c0a73593703fd719a61`. With crane v0.20.2
(release tarball sha256-checked against the pin the workflows use) and cosign v3.1.1 (release binary
checked against the release's `cosign_checksums.txt`), logged in to GHCR with a `read:packages` token into a
throwaway Docker config:

1. `crane digest ghcr.io/jikig-ai/iron-proxy@<pin digest>` returned the pin digest; `crane manifest` of it is an
   OCI index whose `linux/amd64` child is the digest above.
2. `cosign verify --offline --trusted-root=apps/web-platform/infra/cosign-trusted-root.json
   --certificate-identity https://github.com/jikig-ai/soleur/.github/workflows/iron-proxy-image-mirror.yml@refs/heads/main
   --certificate-oidc-issuer https://token.actions.githubusercontent.com --certificate-github-workflow-repository
   jikig-ai/soleur --certificate-github-workflow-ref refs/heads/main ghcr.io/jikig-ai/iron-proxy@<pin digest>`
   exited 0 (the `soleur-ai/soleur` pair answered identity mismatch, as expected before the ADR-340 transfer).
3. `crane export ghcr.io/jikig-ai/iron-proxy@<amd64 child> fs.tar`, `tar -xf fs.tar usr/local/bin/iron-proxy`,
   `sha256sum` gave `ffc438b55c104b896a918dca74fb8b016d0b5e84bf12349586d50e07ea5c9b1f`.
4. Cross-check: the same child exported anonymously from `docker.io/ironsh/iron-proxy` gives the same sha256
   (the measure workflow's test mode read those bytes until #14436).
