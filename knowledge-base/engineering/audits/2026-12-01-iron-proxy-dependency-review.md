---
title: "iron-proxy dependency review: NFR-034 bus factor and the AP-012 checklist (gate A-5)"
date: 2026-12-01
issue: 11637
epic: 9601
parent: 9543
gate: "A-5 of knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md"
adr: "knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md"
pin: "apps/web-platform/infra/iron-proxy-image.provenance.md"
owners: "CTO agent (bus-factor substance); CLO agent (the AP-012 section)"
---

# iron-proxy dependency review (2026-12-01)

The egress credential injector of ADR-325 runs the third-party iron-proxy image. Gate A-5 requires,
before any production configuration references that image, that it is mirrored to our registry and
pinned by digest, and that this review and the AP-012 checklist are complete. This file is the
review and the checklist. The pin itself lives only in
`apps/web-platform/infra/iron-proxy-image.provenance.md`.

## What we depend on

| Item | Value | Label |
|---|---|---|
| Image | the index pinned in the provenance file (Docker Hub tag `0.56.0`; two platforms, two build attestations) | measured 2026-12-01 |
| Source | `github.com/paradigmxyz/iron-proxy`, tag `v0.56.0` = commit `3d96ce8dd2ca093051b75ccb0c9e5e1db52d1c04` (committed 2026-11-04) | measured 2026-12-01 |
| Licence at that commit | Apache-2.0 | measured 2026-12-01 |
| Base image | upstream `Dockerfile.release` is `alpine:latest` plus the release binary; inside the digest, Alpine 3.24.3 with 18 apk packages, eight of them GPL-2.0-only (BusyBox among them); package list in the provenance file. The image config carries no labels (no `org.opencontainers.image.source`) | Dockerfile read from file; packages measured 2026-12-01 (upstream SPDX SBOM attestation, amd64); labels measured 2026-12-01 (`crane config`, amd64 child) |
| Size of the code | about 1.5 MB of Go, 134 module requirements in `go.mod` at `v0.56.0` | measured 2026-12-01 (GitHub API) |

## NFR-034 bus-factor review

Measured 2026-12-01 through the GitHub API.

| Signal | Reading |
|---|---|
| Owner | the `paradigmxyz` organization |
| Archived or disabled | no |
| Contributors (non-bot) | 15; one maintainer authored 166 commits, no other contributor more than 2 |
| Commits since 2026-09-01 | 32 by 11 authors; the same maintainer 20, dependabot 4, nine others 1 each |
| Releases | v0.54.0 2026-10-21, v0.55.0 2026-11-02, v0.56.0 2026-11-04, v0.57.0 2026-11-18, v0.58.0 2026-11-18, v0.59.0 2026-11-19, v0.60.0 2026-11-25, v0.61.0 2026-11-25 |
| Last push | 2026-11-29 |
| Popularity | 892 stars, 76 forks, 49 open issues |
| Published security advisories | 2 (one high, one medium); the upstream releases that addressed them, 0.53.0 and 0.50.0, both predate the pinned 0.56.0 (advisory ids recorded on issue #12569, comment 7329344202) |

**Verdict.** Bus factor 1: the project is in practice one maintainer, with a fast release cadence.
Ruled by CTO agent, 2026-12-01: accepted for dark adoption only (broker flag off). It must be
reviewed again before the flag leaves dark.

**Mitigations.**

1. Digest pin. The image is pinned by index digest, so an upstream re-tag or a compromised later
   release cannot change what we run.
2. Two private copies, after the post-merge runs. Once the `mirror` run and the `verify` run of PR-3
   obligation 1 are green, GHCR and zot (the production pull path, ADR-096) both hold the pinned
   index, so an upstream deletion does not take the image away. Until then the only copy is Docker
   Hub's. GHCR is not zot's restore source for this image until PR-3 adds it to the restore pin set
   (obligation 7).
3. Source recorded. The tag, commit and licence at the pinned version are recorded in the
   provenance file.
4. Fork-and-build fallback. If upstream disappears or goes hostile, we fork the repository at the
   recorded commit and build the binary and image ourselves (goreleaser config and
   `Dockerfile.release` are in the repository). Owner: the CTO agent, on the trigger. Size: a
   single Go binary, about 1.5 MB of source and 134 module requirements; the Alpine base would be
   pinned by digest in our own build.
   > Addendum 2026-12-27 (#14436; Ruled by CTO agent, 2026-12-27; takes effect on the merge of PR #14790): this
   > is now the normal path, not a fallback. We build the image from an unmodified upstream commit with a reviewed
   > recipe (`apps/web-platform/infra/iron-proxy-build/`), without goreleaser and without `Dockerfile.release`, on a
   > distroless base pinned by digest. No fork exists: the source is upstream's own repository. The bus factor of 1
   > stands. The pin is still v0.56.0 until the re-pin pull request merges; that pull request re-opens this review.

**If the upstream digest disappears from Docker Hub.** Once both private copies hold it and PR-3
has pointed production at zot and added the image to zot's restore pin set, nothing breaks:
production pulls from zot, and zot restores from GHCR. A re-mirror is then impossible, so the
copies must not be deleted, and the fork-and-build fallback becomes the path for any change. If the
digest disappears before the mirror run, the pin cannot be mirrored, and fork-and-build (which
re-arms B-2) is the only path.
Run the `verify` mode of `.github/workflows/iron-proxy-image-mirror.yml` to confirm both copies
still hold the pin.

> **Superseded on the merge of PR #14790 (#14436), as to the re-mirror and the fork:** no mode mirrors the v0.56.0 pin again, whether or
> not Docker Hub still has it. A lost copy is restored with "A lost copy of the pin" in
> `knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md`. The path for any change is our own recipe, not a fork, and a new
> digest still re-arms B-2. The copies must not be deleted while v0.56.0 is the pin or may be needed for rollback; after that, deletion is
> the owner's decision (AP-012 item 2).

**Re-review triggers.** Any one of these re-opens this review:

- any change of the pinned version (every re-pin also re-reads the licence at the source tag and
  the package licences in the image's SBOM);
  > **Superseded on the merge of PR #14790 (#14436), as to the SBOM and the source tag:** a self-built image has no SBOM and may be
  > built from a commit after the tag. For it, the re-pin re-reads the licence at the source commit, and the licences of the base
  > packages and of the linked Go modules, matched to a package listing of the built image.
- before the broker flag leaves dark;
- the maintainer leaves, or the repository is archived, transferred or relicensed;
- 90 days with no release;
- a GHSA touching the grpc transform, allowlist, secrets, tunnel or TLS code.

## Re-review for the re-pin, 2026-12-28 (#14436)

Takes effect on the merge of the re-pin pull request; void if it does not merge. The pin moves to our own build `v0.65.0-soleur.1`, so the
first re-review trigger fires.

**What we now depend on.** Upstream commit `aa1d2c01e931209b533f764acf0dc306b1143f90`, three commits after v0.65.0, unmodified, under
Apache-2.0. The image has one platform (`linux/amd64`), no build attestation, and the distroless base named in the recipe. The bus factor was not
measured again; the last reading is 1. The CTO's acceptance stays for dark adoption only: the review is still repeated before the flag leaves dark.

**Linked Go modules.** The module list was read from the built binary (`go version -m`, sha256 of the binary checked against the pin), and each
licence from the licence files of the module at that version. 87 modules are linked; every one has a licence file, and none is under GPL, LGPL or
AGPL.

| Licence | Modules | Which |
|---|---|---|
| Apache-2.0 | 35 | `cloud.google.com/go/compute/metadata` v0.9.0; `github.com/aws/aws-sdk-go-v2` v1.49.1; `github.com/aws/aws-sdk-go-v2/aws/protocol/eventstream` v1.7.30; `github.com/aws/aws-sdk-go-v2/config` v1.33.30; `github.com/aws/aws-sdk-go-v2/credentials` v1.21.11; `github.com/aws/aws-sdk-go-v2/feature/ec2/imds` v1.20.13; `github.com/aws/aws-sdk-go-v2/internal/configsources` v1.5.16; `github.com/aws/aws-sdk-go-v2/internal/endpoints/v2` v2.8.16; `github.com/aws/aws-sdk-go-v2/internal/v4a` v1.5.16; `github.com/aws/aws-sdk-go-v2/service/internal/accept-encoding` v1.13.28; `github.com/aws/aws-sdk-go-v2/service/internal/checksum` v1.11.17; `github.com/aws/aws-sdk-go-v2/service/internal/presigned-url` v1.14.16; `github.com/aws/aws-sdk-go-v2/service/internal/s3shared` v1.20.16; `github.com/aws/aws-sdk-go-v2/service/s3` v1.118.1; `github.com/aws/aws-sdk-go-v2/service/secretsmanager` v1.52.1; `github.com/aws/aws-sdk-go-v2/service/signin` v1.15.0; `github.com/aws/aws-sdk-go-v2/service/ssm` v1.85.1; `github.com/aws/aws-sdk-go-v2/service/sso` v1.40.0; `github.com/aws/aws-sdk-go-v2/service/ssooidc` v1.45.0; `github.com/aws/aws-sdk-go-v2/service/sts` v1.56.1; `github.com/aws/smithy-go` v1.29.0; `github.com/dylibso/observe-sdk/go` v0.0.0-20240828172851-9145d8ad07e1; `github.com/go-jose/go-jose/v4` v4.1.6; `github.com/go-logr/logr` v1.4.4; `github.com/go-logr/stdr` v1.2.2; `github.com/opentracing/opentracing-go` v1.2.0; `github.com/tetratelabs/wabin` v0.0.0-20230304001439-f6f874872834; `github.com/tetratelabs/wazero` v1.12.0; `github.com/uber/jaeger-client-go` v2.30.0+incompatible; `github.com/uber/jaeger-lib` v2.4.1+incompatible; `go.opentelemetry.io/auto/sdk` v1.2.1; `go.opentelemetry.io/proto/otlp` v1.11.0; `google.golang.org/genproto/googleapis/api` v0.0.0-20260928230214-8a89bd6388cc; `google.golang.org/genproto/googleapis/rpc` v0.0.0-20260928230214-8a89bd6388cc; `google.golang.org/grpc` v1.85.0 |
| MIT | 17 | `github.com/1Password/connect-sdk-go` v1.5.3; `github.com/cenkalti/backoff/v4` v4.3.0; `github.com/cenkalti/backoff/v5` v5.0.3; `github.com/cespare/xxhash/v2` v2.3.0; `github.com/gobwas/glob` v0.2.3; `github.com/gobwas/httphead` v0.1.0; `github.com/gobwas/ws` v1.6.0; `github.com/ironsh/onepassword-sdk-go` v0.0.0-20260430210150-17395b1aedb5; `github.com/jackc/pgpassfile` v1.0.0; `github.com/jackc/pgservicefile` v0.0.0-20240606120523-5a60cdf6a761; `github.com/jackc/pgx/v5` v5.11.0; `github.com/klauspost/cpuid/v2` v2.0.12; `github.com/mitchellh/mapstructure` v1.5.0; `github.com/ryanuber/go-glob` v1.0.0; `github.com/wasilibs/go-pgquery` v0.0.0-20261124022233-3939604ca45d; `github.com/wasilibs/wazero-helpers` v0.0.0-20250123031827-cd30c44769bb; `go.uber.org/atomic` v1.9.0 |
| BSD-3-Clause | 12 | `github.com/extism/go-sdk` v1.7.1; `github.com/google/uuid` v1.6.0; `github.com/grpc-ecosystem/grpc-gateway/v2` v2.30.0; `github.com/ianlancetaylor/demangle` v0.0.0-20251118225945-96ee0021ea0f; `github.com/miekg/dns` v1.1.72; `golang.org/x/crypto` v0.62.0; `golang.org/x/net` v0.65.0; `golang.org/x/oauth2` v0.38.0; `golang.org/x/sys` v0.51.0; `golang.org/x/text` v0.45.0; `golang.org/x/time` v0.12.0; `google.golang.org/protobuf` v1.36.12 |
| MPL-2.0 | 11 | `github.com/hashicorp/errwrap` v1.1.0; `github.com/hashicorp/go-cleanhttp` v0.5.2; `github.com/hashicorp/go-multierror` v1.1.1; `github.com/hashicorp/go-retryablehttp` v0.7.8; `github.com/hashicorp/go-rootcerts` v1.0.2; `github.com/hashicorp/go-secure-stdlib/parseutil` v0.2.0; `github.com/hashicorp/go-secure-stdlib/strutil` v0.1.2; `github.com/hashicorp/go-sockaddr` v1.0.7; `github.com/hashicorp/golang-lru/v2` v2.0.7; `github.com/hashicorp/hcl` v1.0.1-vault-7; `github.com/hashicorp/vault/api` v1.23.0 |
| Apache-2.0, with parts under BSD-3-Clause | 8 | `go.opentelemetry.io/otel` v1.47.0; `go.opentelemetry.io/otel/exporters/otlp/otlplog/otlploggrpc` v0.23.0; `go.opentelemetry.io/otel/exporters/otlp/otlplog/otlploghttp` v0.23.0; `go.opentelemetry.io/otel/log` v1.47.0; `go.opentelemetry.io/otel/metric` v1.47.0; `go.opentelemetry.io/otel/sdk` v1.47.0; `go.opentelemetry.io/otel/sdk/log` v1.47.0; `go.opentelemetry.io/otel/trace` v1.47.0 |
| Apache-2.0, with parts under MIT | 1 | `gopkg.in/yaml.v3` v3.0.1 |
| BSD-2-Clause | 1 | `github.com/pkg/errors` v0.9.1 |
| BSD-3-Clause, with PostgreSQL parts under the PostgreSQL licence | 1 | `github.com/pganalyze/pg_query_go/v6` v6.2.5 |
| CC0-1.0 | 1 | `github.com/zeebo/blake3` v0.2.4 |

Upstream replaces `github.com/1password/onepassword-sdk-go` v0.4.0 with `github.com/ironsh/onepassword-sdk-go`; the table names what is linked.
The table reads the licence file at the root of each module. Linked parts with a licence file of their own:

- BSD-3-Clause: `internal/sync/singleflight` in `aws-sdk-go-v2` and in `smithy-go`, the `stdlib` JSON package in `smithy-go`, `json` in `go-jose/v4`,
  and `simplelru` in `golang-lru/v2` (`LICENSE_list`).
- PostgreSQL licence: the parser code in `go-pgquery` (`internal/cparser/COPYRIGHT`), from which `libpg_query.so` is built.

The Go 1.27.5 standard library (BSD-3-Clause) is linked too and is no row of a module list.

The MIT notices and the PostgreSQL notice are in `knowledge-base/legal/notices/injector-linked-modules-mit.md`.

**Changed behaviour from v0.56.0.** Read from upstream's release notes and source, and listed in part 5 of
`knowledge-base/project/plans/archive/20261227-192300-2026-12-27-feat-iron-proxy-self-build-and-repin-plan.md`. Three changes reach a session and have no
measured row, so they are noted on #13946 for flag-on: a tunnel with no client bytes for 5 seconds, or a TLS handshake longer than that, is
closed; a path with a dot segment behind a backslash or before a `;` gets the injector's own 400 before the hook, as v0.56.0 already did for the plain form, and the injector now writes its own log line for each such 400; and a response with trailers now announces them and loses its
`Content-Length`. Both versions forward trailers; the plan's row on them says that a session row covers this, and none does.

**Prebuilt WebAssembly inside three modules.** We compile their Go code, not these files, and the module checksum covers them:

- `core.wasm` in `github.com/ironsh/onepassword-sdk-go` (9,496,396 bytes, sha256 `ee73572134c6cda202703cfa41c9c9223180bd7affba88f749261ea277657099`):
  1Password's own core. The module ships no source for it. Its licence file is MIT, but the third-party contents of the file are
  not known, so that licence does not settle them.
- `extism-runtime.wasm` in `github.com/extism/go-sdk` (BSD-3-Clause), the runtime that loads it.
- `libpg_query.so` and `memory.wasm` in `github.com/wasilibs/go-pgquery` (MIT, with a notice for pganalyze's BSD-3-Clause code): the PostgreSQL
  query parser. The first is WebAssembly in spite of its name.

Our configuration uses neither the 1Password source nor the PostgreSQL proxy. A vulnerability inside one of these files would not show in the scan of
Go modules.

## Re-review for the re-pin to `v0.67.0-soleur.1`, 2027-01-01 (#14436)

Takes effect on the merge of the `feat-iron-proxy-pin-v067` pull request; void if it does not merge. The pin moves from `v0.65.0-soleur.1` to `v0.67.0-soleur.1`, so the first re-review trigger fires.

**What we now depend on.** Upstream commit `8c03328e7be5884f43b12afd72e83c7114ba8100` (tag `v0.67.0`, published 2026-12-30T06:31:01Z), unmodified, under Apache-2.0 (`LICENSE` unchanged; no `NOTICE` file; `transform.proto` unchanged). Same Go image (`golang:1.27.5` by digest), same distroless base image (`gcr.io/distroless/static-debian13:nonroot@sha256:8ce6dd87e9823c5b48dcfb2c8604714ccb351ce59607327bcc4957448da279b5`, same six system packages), same BuildKit digest. The bus factor was not measured again; the last reading is 1, and the CTO's acceptance stays for dark adoption only (re-reviewed before the flag leaves dark).

**Linked Go modules.** Read on 2027-01-01 from the built binary (`go version -m`, binary sha256 `6c3c20c99702fbcfdecf7972dca7b1ee7e0a1fbb5c647b7ff24a148b16b72dff` verified against the recipe), with every changed module downloaded and verified (`go mod verify`) through the Go module proxy. Still **87 linked modules**: zero added, zero removed, and zero licence class changes. Only 27 module versions bumped inside two existing families:

| Licence | Bumped modules | Versions in `v0.67.0-soleur.1` |
|---|---|---|
| Apache-2.0 | 20 | `github.com/aws/aws-sdk-go-v2` v1.51.1 (from v1.49.1); `aws/protocol/eventstream` v1.8.1; `config` v1.34.2; `credentials` v1.22.2; `feature/ec2/imds` v1.20.16; `internal/configsources` v1.5.19; `internal/endpoints/v2` v2.8.19; `internal/v4a` v1.5.19; `service/internal/accept-encoding` v1.13.31; `service/internal/checksum` v1.11.20; `service/internal/presigned-url` v1.14.19; `service/internal/s3shared` v1.21.1; `service/s3` v1.119.2; `service/secretsmanager` v1.53.2; `service/signin` v1.16.2; `service/ssm` v1.86.2; `service/sso` v1.41.2; `service/ssooidc` v1.46.2; `service/sts` v1.57.2; `github.com/aws/smithy-go` v1.31.2 (from v1.29.0) |
| Apache-2.0 (1) and Apache-2.0 with BSD-3-Clause parts (6) | 7 | `go.opentelemetry.io/auto/sdk` v1.2.2 (from v1.2.1); `go.opentelemetry.io/otel`, `otel/log`, `otel/metric`, `otel/sdk`, `otel/sdk/log`, `otel/trace` all v1.48.0 (from v1.47.0) |

Every bumped module carries its Apache-2.0 `LICENSE`/`LICENSE.txt` file; `aws-sdk-go-v2` and `smithy-go` carry `NOTICE.txt`/`NOTICE` as before. None of the 17 MIT modules or `github.com/pganalyze/pg_query_go/v6` / `github.com/wasilibs/go-pgquery` changed version; `knowledge-base/legal/notices/injector-linked-modules-mit.md` now covers both `v0.67.0-soleur.1` and `v0.65.0-soleur.1` per CLO ruling L4. Nothing on the CLO L4 stop list (GPL/LGPL/AGPL/SSPL/BUSL, source-available, non-commercial, unknown, missing licence, changed upstream `LICENSE`, or unknown prebuilt binary) was found.

**Prebuilt WebAssembly files.** Unchanged from `v0.65.0-soleur.1`: the three modules (`github.com/ironsh/onepassword-sdk-go`, `github.com/extism/go-sdk`, `github.com/wasilibs/go-pgquery`) stayed at identical versions and checksums, and no other linked module contains a non-test prebuilt binary.

**Changed behaviour from `v0.65.0-soleur.1` and full diff reading.** The full 67-file diff (`aa1d2c01e931209b533f764acf0dc306b1143f90..8c03328e7be5884f43b12afd72e83c7114ba8100`, 23 commits, +5,727 / -708 lines, including `go.mod` and `go.sum`) was read on 2027-01-01. No unexpected outbound network path, telemetry, or credential bypass was added. The five behaviour changes reaching our chain (#251 503 + `Retry-After: 1` on CONNECT transform error, #307 bytes past `max_request_body_bytes` streamed if a hook CONTINUEs without a body, #333 32 MiB replay buffer + HTTP/2 `REFUSED_STREAM` retry + `http.NoBody` for empty requests, #348 SNI allowlist check before leaf cert minting + expanded default deny CIDRs) are covered by the probe and session rows of PR #15033 and `feat-iron-proxy-pin-v067`.

## AP-012 new-vendor checklist

Ruled by CLO agent, 2026-12-01 (the operator keeps an optional veto); items 2 and 6 corrected by
ruling R-L7 the same day. iron-proxy is not a vendor and not a processor: it is third-party software
we run ourselves. No personal data of our users reaches Paradigm or Docker; the anonymous pull sends
the runner IP and request metadata. Whether iron-proxy itself opens any connection at runtime is
unmeasured (condition 1). The checklist is completed anyway because gate A-5 names it.

Three conditions hold every N/A answer below:

1. The N/A answers depend on gate B-9. That iron-proxy opens no outbound connection of its own is
   unmeasured, not a fact; if B-9 finds any connection other than through the forwarder, items 2-6
   re-open.
2. The flag-on processing is the PA-2 extension owned by gate B-8. This checklist does not
   discharge it.
3. The N/A answers rest on there being no new recipient, not on gate A-4.

| # | Item | Answer |
|---|---|---|
| 1 | Expense ledger | N/A: zero cost, no account, no contract. Storage is under the existing Hetzner Volume (registry, 60 GB) and GitHub rows; operations decides any ledger change. |
| 2 | DPA | N/A: no new processor. GHCR is used under the existing GitHub terms, zot under the existing Hetzner AVV. The image holds no personal data of our users. Its amd64 build attestation (SLSA provenance layer `sha256:cc74434ef425fdd7e38bf6a430b50e947976720e98132931ad83347c2988b962`, measured 2026-12-01; the arm64 attestation was not read) carries the upstream release actor's GitHub login and id, and the pusher's and head-commit author's names and email addresses, as upstream published them on Docker Hub. The mirror keeps them unchanged because the digest must stay the pin. We make no other use of them. **Superseded on the merge of the re-pin pull request (#14436), as to the attestation data in the pinned image:** the self-built index carries no build attestation, so it holds none of the upstream names and email addresses. The v0.56.0 copies still hold them. Deleting them from GHCR and zot is an owner decision that has not been made. The owner is asked once the new pin is proven and v0.56.0 is no longer needed for rollback, and before any flag-on in production. Until the owner decides, we do not delete them; zot's own retention may still drop its copy. Tracked in #14829, item 3. |
| 3 | Privacy Policy | N/A: no new recipient, category, basis or activity. |
| 4 | Data Protection Disclosure 4.2 | N/A: as item 3. |
| 5 | GDPR Policy 2.2, 3.x, 4.2, 6 and 10 | N/A: as item 3. B-8 owns the register amendment at flag-on. |
| 6 | International transfer | N/A as to our users' data, and no new transfer instrument. The upstream attestation data in item 2 is copied unchanged from Docker Hub (US) to GHCR (US, under the existing GitHub terms) and zot (EU). **Superseded on the merge of the re-pin pull request (#14436), as to the upstream attestation data:** the new image contains none, so nothing of that kind is copied. The v0.56.0 copies stay as described unless the owner decides to delete them (item 2). |
| 7 | Grep the legal documents for blanket statements the change could contradict | Run; nothing new (below). |

> **Addendum 2026-12-27 (#14436; takes effect on the merge of PR #14790; CLO ruling of 2026-12-27):** we build iron-proxy ourselves
> from an unmodified upstream commit. The build job on a GitHub-hosted runner fetches source from github.com, Go modules from
> proxy.golang.org and sum.golang.org, and base images from mirror.gcr.io and gcr.io (Google). All are anonymous, with no account,
> click-through or payment. They receive the runner's IP address and request metadata, and no personal data of our users. Google
> states that the Go services log the client IP address and the full request URL, and keep IP addresses no longer than 30 days
> (`https://proxy.golang.org/privacy`, read 2026-12-27). Google is not our processor for this. Items 1 and 3 to 5 stay N/A for the
> reasons given. Items 2 and 6 are marked in their cells. Item 7 was run again on 2026-12-27: the first pattern finds 14 lines
> (7 in each folder). All of them say when provider packs or a search model are baked into our own application image, and none is
> about iron-proxy or where its image comes from. The broad pattern finds 311 lines in 14 files. No statement is contradicted.

**Item 7, the grep.** Run 2026-12-01 over `docs/legal` and `plugins/soleur/docs/pages/legal`:

```bash
grep -rniE 'container image|docker hub|image registr|iron-?proxy' docs/legal plugins/soleur/docs/pages/legal | wc -l
# 0
grep -rniE 'sub-?processor|EU[- ]only|only (in|within) the EU|container image|docker hub|registr(y|ies)' docs/legal plugins/soleur/docs/pages/legal | wc -l
# 218 lines in 12 files
```

The 218 broad hits are sub-processor lists, company-registry numbers, the code-static template
registry, and the "EU-only hosting" statements (for example Privacy Policy, "hosted on Hetzner data
centres in the EU -- EU-only processing"). Those statements are about where personal data is
processed. The mirror copies a container image holding no personal data of our users into GHCR,
which already holds our CI-built images under the existing GitHub terms and the GitHub expense-ledger
row, and into zot on Hetzner in the EU. No
statement is contradicted. Two runtime contradictions are already known and owed elsewhere, not
re-argued here: the DPIA memo's section 11 (the "TLS end-to-end" residual and Schedule 4 item 18 (v))
and section 13 item 4 ("no network egress by default").

**Licence (CLO ruling L3).** Copying the unmodified image into a private registry and running it
only on our hosts is reproduction under Apache-2.0 section 2, not distribution under section 4, so
there is no NOTICE or publication duty; the same digest keeps upstream notices intact. The image is
`alpine:latest` plus the binary, so it carries Alpine packages under other licences (GPL-2.0
BusyBox among them). Condition: every copy stays private; zot stays non-public (otherwise #10136 is
void). A public copy is redistribution and needs a CLO re-ruling first. The name is used only to
identify the software (section 6).

> **Addendum 2026-12-27 (#14436, CLO ruling of 2026-12-27):** L3 also covers the self-built image. Compiling an unmodified commit and
> copying the result privately is reproduction under Apache-2.0 section 2. The sentences on the unmodified image, the same digest and
> `alpine:latest` describe v0.56.0 only. The new base is `gcr.io/distroless/static-debian13:nonroot` by digest, with base-files,
> ca-certificates, media-types, netbase, tzdata and tzdata-legacy, some under GPL-2.0 or MPL-2.0. Its copyright files stay in the image, and the
> iron-proxy `LICENSE` is added. The public build recipe is not a copy of the work. A copy in an Actions artifact, an Actions cache or a
> release asset of this public repository is a public copy and is forbidden. Until the merge of PR #14790, `egress-chain-measure.yml`
> keeps the upstream v0.56.0 binary in the Actions cache, which anyone able to open a pull request can read. That pull request removes
> the cache steps; the entries that exist are deleted right after its merge, and the deletion is recorded on #14436.

> **As to the linked Go modules (#14436, CLO ruling of 2026-12-27):** the image does not carry the licence texts of the Go modules
> linked into the binary, and it has no SBOM. For the modules in the built image's package listing, the public index deps.dev (read
> 2026-12-27) gives only MIT, BSD, Apache-2.0, MPL-2.0 and CC0-1.0. It has no entry for `github.com/ironsh/onepassword-sdk-go`, whose
> `LICENSE` at the linked commit is MIT. The notice and source duties of Apache-2.0, BSD and MPL-2.0 attach to distribution, so they do
> not arise while every copy is private. The MIT text asks for its notice in "all copies" and does not mention distribution. For those
> modules the missing notice is accepted as a low risk while every copy is private, not as the absence of a duty. The re-pin pull request
> records each linked module's licence, read from its source and matched to a package listing of the built image, and adds the MIT notices
> to this repository. It also names the prebuilt `core.wasm` that the 1Password SDK module embeds. A public copy needs a CLO re-ruling
> first (L3), and would need the modules' notices and the source duties of MPL-2.0 and GPL-2.0.

The engine reads GHCR package visibility before the push (404, no package yet, proceeds; an
existing non-private package fails before any push) and after it (a 404 is re-read up to three more
times for API lag; anything but a 200 reading `private` on the final read, a lasting 404 included,
fails before the zot copy, and a non-private 200 fails at once). The check detects a public package; it does
not prevent one, so one may exist between the push and that reading. GitHub cannot make a public
package private again, so the remedy for a public reading is deleting the package (an operator
action) and recording the window from push to deletion. Before any re-run, a CLO ruling under
L6(b) decides whether Apache-2.0 section 4 or GPL-2.0 (BusyBox) duties arose in that window
(ruling R-L8). Guard 2b of the guard test pins every statement of each engine mode, in order, and
Guard 2c drives each packages-API answer through the engine's own functions.

GHCR visibility, measured 2026-12-01 (read-only `gh api`): the package `jikig-ai/iron-proxy` does
not exist yet (404), so there is no copy to measure. The control package `soleur-inngest-bootstrap`,
pushed by this repository's CI, reads `private`. PR-3 records the mirror and verify readings
(obligation 1).

**Docker Hub terms.** The mirror pulls anonymously, which is use under Docker's terms with no
account; it is IP-rate-limited and sends only the runner IP and request metadata. Production
already pulls `ubuntu/squid` this way. Terms: `https://www.docker.com/legal/docker-terms-use/`
(the old `docker-terms-service` URL redirects there); limits:
`https://docs.docker.com/docker-hub/usage/`. Both retrieved 2026-12-01.

> **Superseded on the merge of PR #14790 (#14436), as to the mirror:** `mirror` mode no longer pulls from Docker Hub. The measure
> workflow's test mode still does, by digest and anonymously, until the re-pin pull request merges.

**What becomes an operator decision (CLO ruling L6).** Only if (a) an account, click-through or
paid terms are accepted with Docker, Paradigm or a new provider; (b) a copy is made public; (c) B-9
or later evidence shows iron-proxy connecting other than through the forwarder; (d) a re-pin lands
on a non-permissive licence; (e) the zot exposure that voids #10136 happens.

## PR-3 obligations

The single list. ADR-325's amendment and the DPIA memo's section 14 point here.

1. Before any production configuration references the image, a green `mirror` run and a green
   `verify` run (at least three hours later, and newer than the last zot recut or replace) are
   recorded in the provenance file: run ids, the observed index digest at GHCR and zot, and the
   GHCR visibility.
   > Addendum 2026-12-06 (PR-3a0, CTO F36-F50): those runs must also verify both signatures with the
   > pinned identities (`signed=2`). The copies made on 2026-12-02 carry no signature, so they do not
   > satisfy this obligation; the first signing `mirror` run does.
   > **From the merge of PR #14790 (#14436):** `mirror` publishes the candidate, so the check at least three hours later is
   > `verify-candidate`, with `signed=2` as above. `verify` reads only the pin, so it proves nothing about a newly published image
   > until the pin names it. Both runs for a new image are recorded as this obligation says before its re-pin pull request merges.
   > The recorded runs for the v0.56.0 pin stand.
2. Production configuration references the image by the pinned digest from zot, never by tag and
   never from Docker Hub.
   > **Addendum 2026-12-10 (PR-3b2, CTO R17, CLO L13):** the injector binary reaches production only inside the app image, which deploys from zot as before. Before `docker build`, the release workflow pulls the image by the pinned digest from the private GHCR mirror with `crane pull`. It then runs `cosign verify --offline` with the pinned identities, issuer and trusted root (`apps/web-platform/infra/iron-proxy-cosign.env`) and checks the binary's sha256 against the committed constant; the Dockerfile checks it again. GHCR is accepted as the build source because it holds the same signed index as zot under the same identity check. Any failure fails the build, with no fallback to a tag or to Docker Hub. The CI measurement's test mode pulls Docker Hub by the same digest without cosign and checks the same sha256. It is not production configuration, and the release workflow cannot select it.
   > **Superseded on the merge of the re-pin pull request (#14436), as to the test mode:** it rebuilds the binary from the pin's recipe and checks the same sha256. Nothing reads iron-proxy from Docker Hub any more.
3. The CLO re-screen of section 13 item 5 of the DPIA memo confirms gate A-5 against that run.
4. Gate B-9 is measured (no connection except through the forwarder; fail closed with the hook
   down), and this file's AP-012 answers are re-confirmed against it.
5. This bus-factor review is repeated before the broker flag leaves dark.
6. Guard 3 in `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` (a closed allowlist of
   the tracked files that name the image or the pin digest) admits, in the same PR, exactly the
   files PR-3 adds the reference to.
   > Addendum 2026-12-10 (PR-3b2, CLO L13, AC-L16): Guard 3 admits by exact path `.github/workflows/reusable-release.yml`, `.github/workflows/egress-chain-measure.yml`, `apps/web-platform/Dockerfile`, `apps/web-platform/infra/fetch-iron-proxy-binary.sh` and `apps/web-platform/infra/iron-proxy-cosign.env`, and its grep now also covers the binary's sha256. Among production files only the fetch script names the digest, and only it and the Dockerfile name the sha256 (Guard 5).
7. Restore: the image joins zot's restore pin set (`REQUIRED_PINS` and the `FLOOR` count in
   `scripts/registry-pull-path-health.sh`, and the restore manifest) so a zot store loss restores
   it from GHCR, landing together with obligation 8.
   > Addendum 2026-12-10 (PR-3b2, CTO ruling on AC-L8; CLO confirmation owed at the L-i re-screen): under CTO R17 no host and no production path pulls the iron-proxy image from zot; the binary reaches production only inside `soleur-web-platform`, which is already in `REQUIRED_PINS` (FLOOR stays 4) and is cosign-verified at deploy by `ci-deploy.sh`. The injector's restore path is therefore the release fetch itself: `fetch-iron-proxy-binary.sh --mode release` reads GHCR (the restore source) and refuses an unsigned or wrongly signed index with the identities in `iron-proxy-cosign.env` (obligation 8's restore half, same identity check as F36), tested in `iron-proxy-image-pin.test.ts`. The iron-proxy image stays out of `REQUIRED_PINS`; a premise-guard test fails if `ci-deploy.sh` or any `cloud-init*.yml` starts naming the image, which reopens this obligation as originally written. Recovery if the GHCR package is lost (every web-platform release then fails, by design with no fallback): re-run `iron-proxy-image-mirror.yml` in `mirror` mode, which pulls the pinned digest again and re-signs it.
   > **Superseded 2026-12-27 (#14436), as to that recovery:** from the merge of PR #14790, `mirror` mode publishes the
   > candidate and never the pin. A lost copy of the pin is restored with "A lost copy of the pin" in
   > `knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md`.
8. Signing: the mirrored index is cosign-signed at GHCR and zot (ruling T7); restore refuses an
   unsigned image, so this lands with obligation 7.
   > Addendum 2026-12-06 (PR-3a0, CTO F36, F37, F42): signing lands first, in PR-3a0, ahead of
   > obligation 7. The index is signed once at GHCR and its signature tag is carried to zot before the
   > image, then verified at both. The restore half ("restore refuses an unsigned or wrongly signed
   > image") lands with obligation 7 in PR-3b, with the same identity check (F36).
9. Freshness: an upstream release and GHSA poll for iron-proxy (ruling T6), and image CVE scan
   coverage for the pinned digest.
   > Addendum 2026-12-10 (PR-3b2, CLO L2): a flag-on condition, not a merge condition. Nothing in production runs the baked binary while the B-1 seam refuses every chain, so PR-3b2 may merge without the poll and the scan. They are tracked in #13946, milestoned with #13871, and must be in place before `FLAG_CREDENTIAL_BROKER` goes on. Merge conditions that stand meanwhile: the follow-up issue exists and is milestoned; the bake copies only the binary, never the image's Alpine userland; the app image package stays private.
   > Addendum 2026-12-26 (#14436, CTO rulings of the same date): the poll and the scan run daily in `scripts/egress-injector-watch.sh`, and the check still fails, so this obligation is not yet met for flag-on. An upstream advisory counts as closed only when the pinned version provably contains the correction for every entry in it; anything unclear counts as open, and a full page of 100 advisories fails the check because more may exist. The scan gate covers the whole image: any finding with an available update that is critical, high or of unknown severity fails it, and so does a scan that cannot name the image's operating system. The report also splits those findings into the shipped binary and the image's base packages, for information only. A scan of the pinned image on 2026-12-26 with the pinned scanner found 58 such findings, 15 in the binary and 43 in the base packages. The re-pin is held, because no published release passes this gate. It is ruled again on 2027-01-25 or when a flag-on date is set, whichever comes first.
   > **Superseded 2026-12-27 (#14436), as to the hold:** the owner decided on 2026-12-27 to build the image ourselves now, which ends the hold and its 2027-01-25 date (ADR-325, amendment of 2026-12-27). The bar is unchanged: no fixable finding of critical, high or unknown severity in the whole image. From the merge of PR #14790 the daily check is stricter: the scanner must first find a known vulnerable package, it must list the image's Go modules and system packages, and the check fails when an upstream release stays unreviewed for more than 21 days. This obligation stays unmet at least until the re-pin pull request merges and the daily check reads ok on the new pin. The other flag-on conditions on #13946 stand.
10. Values outside the repository: a production value supplied at run time (a Doppler Terraform
    variable, an image environment override, a break-glass mirror argument) is invisible to Guard 3;
    PR-3 adds a deploy-time check that the running injector's digest equals the pin.
    > Addendum 2026-12-10 (PR-3b2, CTO R17, CLO L7): met by construction. The injector is baked into the app image at build time (no run-time image reference exists to override): the release fetch pulls the pinned digest, runs `cosign verify --offline` with the pinned identities and checks the binary's sha256 before the build, and the Dockerfile re-checks the sha256. The app image itself is cosign-verified at deploy by `ci-deploy.sh` with `IMAGE_VERIFY_MODE` defaulting to `enforce` (an unknown value also enforces). The hook spawns the injector only by the absolute constant `/app/bin/egress-injector`, a root-owned 0755 file the app's uid cannot replace. Residual: `IMAGE_VERIFY_MODE=warn` remains an explicit operator override outside the repository; a test shows no tracked production configuration sets it.
11. Visibility over time: the `verify` mode is dispatch-only, so PR-3 decides a recurring read of
    the GHCR package visibility.
    > Addendum 2026-12-10 (PR-3b2, CLO L2): a flag-on condition, not a merge condition, for the same reason as obligation 9; the recurring read is tracked in #13946, milestoned with #13871. Until it lands, the visibility is read by hand. Verify run 47901194358 read it `private` on 2026-12-07. For AC-L16, the CLO agent read both packages with a read-only `gh api /orgs/jikig-ai/packages/container/<package>` on 2026-12-11 at 13:52 UTC, with PR-3b2 at head `7c3a5392`. `jikig-ai/iron-proxy` and `jikig-ai/soleur-web-platform` both read `private`. Visibility belongs to the registry, not to a commit, so this read does not cover a later head. The CLO's L-i re-screen reads both again at the head that merges and records the result in `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3b2.md`. CLO ruling L3's reliance on private reproduction of the vendored `transform.proto` and the baked binary holds only while both packages stay private.
    > **Superseded 2026-12-27 (#14436), as to the vendored `transform.proto`:** that file is in our public repository, so it is distributed and never rested on private reproduction. Apache-2.0 section 4(a) applies, and its header now names the licence text. L3's private-reproduction condition covers the image and the baked binary.
12. B-2 is re-measured on the production image, and the C4 model gains the `egressInjector` element.
