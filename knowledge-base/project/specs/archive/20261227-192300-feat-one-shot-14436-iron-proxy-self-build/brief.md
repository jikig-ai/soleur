# Brief: build iron-proxy ourselves and move the pin (#14436)

Use `Ref`, never `Closes`, for #14436, #11637 and #13946.

## Owner decisions (2026-12-27, in session)

- Build it ourselves now. This supersedes the CTO hold until 2027-01-25. The bar is unchanged: the whole-image scan reads 0 fixable critical and 0 fixable high; fixable unknown gates too, as the watcher does today.
- Nothing is posted upstream now. Build and prove our own version first, then propose the proven change to the upstream project as a pull request. Show the owner the exact text and the account before opening it.

## Holds (stand until the owner says go)

- `Operator-authorizes:` the iron-proxy image mirror run, or any workflow run that publishes our image to GHCR or zot. Ask the owner before dispatching. It must finish before the re-pin PR merges, or web-platform releases fail, so never arm auto-merge on a re-pin PR before that run is approved and green. The workflow runs only on main: consider one PR for the build and mirror path and a second for the pin.
- `FLAG_CREDENTIAL_BROKER` stays off in every environment.

## Read first

- The latest comment on #14436 (2026-12-27), including "Left for later PRs / With the version change": tie `mirror_tag` to `digest`; check that the binary's `--version` equals `mirror_tag`; compare `cve_gating_binary` with a scan of the old pin; extend the watcher's row classifier if the base is not Alpine; run the session rows on the new version, including the path rules from the credential broker reads PR.
- `apps/web-platform/infra/iron-proxy-image.provenance.md`
- `knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md` (fork-and-build fallback, re-review triggers, B-2 re-arm)
- `knowledge-base/project/specs/archive/20261227-004333-feat-one-shot-14436-iron-proxy-repin/decision-challenges.md`

## Measured 2026-12-27

- Pin: v0.56.0. Newest upstream release: v0.65.0 (2026-12-18). Upstream main has one later commit (2026-12-26) that tightens request/response bounds and egress checks.
- `go.mod` says `go 1.27.3` at v0.65.0 and on main; the release workflow takes its toolchain from it. Newest Go is 1.27.5. OSV lists 7 stdlib advisories for 1.27.3, 6 for 1.27.4, 0 for 1.27.5.
- Upstream uses goreleaser-pro. The build is `./cmd/iron-proxy`, `CGO_ENABLED=0`, ldflags `-s -w -X github.com/ironsh/iron-proxy/internal/version.Version=<version>`. `Dockerfile.release` at v0.65.0 is `alpine:latest` plus `ca-certificates` and `openssl`; main pins `alpine:3.24`.
- The v0.65.0 image (Alpine 3.25.1) is behind the 3.25 repository on apk-tools, libapk, busybox, busybox-binsh and ssl_client. The current `alpine:3.24` image is behind its repository on 8 packages, including busybox, apk-tools, libcrypto3, libssl3 and zlib.

## Not measured

- No Grype scan of v0.65.0 or of any self-build. The Grype database did not fit the `/tmp` quota: set `GRYPE_DB_CACHE_DIR` under `/home` (31 GB free). Pinned Grype is 0.119.0. Go module dependencies in the binary may also need bumps, so scan before settling the recipe.
- `infra-privileged` had no required reviewers when #13411 was filed: re-check whether a dispatch writes at once.

## Who decides what

Technical forks (source tag, base image, where the build runs, signing identity, mirror tag naming versus zot's `v.*` retention) go to the CTO agent. Licence and redistribution go to the CLO agent. Neither goes to the owner.
