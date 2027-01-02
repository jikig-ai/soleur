# Stage 1: Install all dependencies (cached when package files unchanged)
# node:24-trixie-slim @ Node 24.23.0 LTS (OpenSSL 3.5.9, Debian 13 Trixie OpenSSH_10.0p2, #13769). Pulled from mirror.gcr.io,
# never bare Docker Hub; the digest decides the image, the tag is informational. To rotate (6 follower sites, all test-checked):
# knowledge-base/engineering/operations/runbooks/build-image-pin-rotation.md
FROM mirror.gcr.io/library/node:24-trixie-slim@sha256:83079001d4ca6bf276035aa1c7b819b9542fc87a858a4fdc52ccc014bbf92143 AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci

# Stage 2: Build Next.js app + compile custom server
FROM deps AS builder
WORKDIR /app
COPY . .

# NEXT_PUBLIC_ vars must be present at build time for client-side inlining
ARG NEXT_PUBLIC_SUPABASE_URL
ARG NEXT_PUBLIC_SUPABASE_ANON_KEY
ARG NEXT_PUBLIC_SENTRY_DSN
# Plugin stats (computed by CI from plugins/soleur/agents/)
ARG NEXT_PUBLIC_AGENT_COUNT
# Web Push VAPID public key (client-side push subscription)
ARG NEXT_PUBLIC_VAPID_PUBLIC_KEY
# Sentry source map upload (builder stage only — not present in runner image)
ARG SENTRY_AUTH_TOKEN
ARG SENTRY_ORG
ARG SENTRY_PROJECT
# SENTRY_URL targets the org-subdomain so sentry-cli source-map upload
# hits the new DE org (Branch C). `eu.sentry.io` is NOT correct here —
# its slug-parser rewrites org slugs ending in `-eu` per learning
# `2026-05-17-sentry-eu-region-host-rewrites-slugs-with-eu-suffix.md`.
ENV SENTRY_URL=https://jikigai-eu.sentry.io/
# next.config.ts bakes both into the client scripts as the Sentry release name. The runner stage
# declares its own pair for /health: an ARG does not cross a FROM.
ARG BUILD_VERSION=dev
ARG BUILD_SHA=dev

RUN npm run build
# #14616: fails the image when the scripts every page loads do not hold the browser Sentry start, that is
# this build's DSN and release. It does not show that the SDK is enabled. It reads the three build arguments above from the environment.
RUN bash scripts/assert-browser-sentry-start.sh
# R3 (feat-dev-signin-bypass): post-build tripwire that fails the prd
# image if dev-only sign-in symbols leak into client chunks or the RSC
# manifest. Scope is documented inside the script — server-bundle
# inclusion of the route handler is by-design and not flagged here.
RUN bash scripts/assert-dev-signin-eliminated.sh
RUN npm run build:server
# Compile next.config.ts to .mjs so the runner stage doesn't need TypeScript
RUN ./node_modules/.bin/esbuild next.config.ts --bundle --format=esm --platform=node --external:@sentry/nextjs --outfile=next.config.mjs
# Runtime Bash synthetic (ADR-079 "Addendum — 2026-10-22 (#10455 b)"): a thin bundle of the dispatcher's own flag read, so
# web-bash-synthetic.sh can ask "which seccomp artifact would a no-egress session get right now" through the SAME code path
# production uses (the Flagsmith identity read, never the env mirror: when Flagsmith does not answer the CLI prints `unresolved` and the
# synthetic skips the run). node_modules stays external (all prod deps), so the bundle is ~26 kB of app code. An image that predates
# it is `no_ping reason=probe_absent`, never a `fail`. test/resolve-sandbox-selector.test.ts builds it with THIS line and runs it.
RUN ./node_modules/.bin/esbuild server/resolve-sandbox-selector-cli.ts --bundle --format=esm --platform=node --target=node24 --packages=external --outfile=infra/lib/resolve-sandbox-selector.mjs
# The egress chain's per-session hook (PR-3b2 of #11637; Guard 10, AC-L13b): ONE bundle, infra/egress-hook.mjs, built only by
# this script from the options object it exports, which test/egress-adapters/iron-proxy/hook-closure.test.ts scans (its
# metafile inputs must sit on a path-keyed allowlist: no Sentry, logger, service-role, Flagsmith or token module). Every
# package is inlined, so the runner needs no devDependency to run it.
RUN node scripts/build-egress-bundles.mjs
# OpenCode sibling broker & pinned native plugin bundles (Stage-2 PR C, #14404, CTO T43).
RUN npm run build:opencode-broker

# Egress credential injector bake (PR-3b2 of #11637, CTO R17, CLO L13; ADR-325). Two stages, then ONE COPY into
# `runner` at the constant spawn path /app/bin/egress-injector (root-owned, 0755: the uid-1001 app cannot replace it).
#
# `egress-injector` is an empty placeholder. The release (reusable-release.yml) and the measure workflow
# (egress-chain-measure.yml) build with the named context `egress-injector=<dir>`, which REPLACES this stage: <dir>
# holds only `iron-proxy`, fetched and checked by infra/fetch-iron-proxy-binary.sh (release: private GHCR mirror by
# digest, cosign verify --offline, committed sha256; measure: a rebuild from the recipe, same sha256). A build
# without that context fails at the COPY below (lstat /iron-proxy: no such file), with no registry fallback. The
# `builder` and `cli-tools` targets ci.yml builds never reach these stages, so they need no context.
#
# `egress-injector-verified` re-checks the sha256 inside the build (the same constant as the fetch script; Guard 5
# in test/infra/iron-proxy-image-pin.test.ts pins both). Only the binary crosses into `runner`, never the rest of
# the image (CLO L2). Image structure: test/c4-likec4-version-pin.test.ts.
FROM scratch AS egress-injector

FROM mirror.gcr.io/library/node:24-trixie-slim@sha256:83079001d4ca6bf276035aa1c7b819b9542fc87a858a4fdc52ccc014bbf92143 AS egress-injector-verified
COPY --from=egress-injector /iron-proxy /out/egress-injector
RUN echo "bbb2bf42d865da33247276affc28f525f15060d61a1d1f195aa4f27b07257dc1  /out/egress-injector" | sha256sum -c - && chmod 0755 /out/egress-injector

# Stage 3: Global CLI tools (the three `npm install -g` layers the runner needs).
# A stage of their own, FROM the pinned base image (never from `builder`, whose build ARGs
# declare SENTRY_AUTH_TOKEN), so that CI can build exactly this stage on every pull request
# (`web-platform-build`, about a minute, npm registry only) instead of a full runner build
# that also needs apt, gh's release page and the Playwright CDN. `runner` is
# FROM this stage, so the move alone changes no layer; editing an install line re-keys that layer and
# everything after it once. Tested for structure in test/c4-likec4-version-pin.test.ts.
FROM mirror.gcr.io/library/node:24-trixie-slim@sha256:83079001d4ca6bf276035aa1c7b819b9542fc87a858a4fdc52ccc014bbf92143 AS cli-tools

# Install Claude Code CLI (needed by Agent SDK)
# KEEP IN SYNC with the `@anthropic-ai/claude-code` pin in package.json: the
# CLI carries a bundled per-model table, and a model ID absent from it silently
# gets 32000 max_tokens instead of 128000 (re-measured 2026-12-23, #6934), so a
# stale pin degrades whichever cron resolves this copy. This was skewed at
# 2.1.79 vs package.json's 2.1.197 until #6934. The crons spawn the package.json
# copy (/app/node_modules/.bin/claude, installed by `npm ci` below); this global
# install is the fallback path. Since #8603
# test/server/inngest/claude-cli-pin-knows-models.test.ts enforces that the two
# pins agree and that the installed bundle knows every tier model id.
# No `--before` on this line: the tree is the package plus its exact-pinned platform
# packages and nothing floating, asserted offline in claude-cli-pin-knows-models.test.ts.
RUN npm install -g @anthropic-ai/claude-code@2.1.354

# LikeC4 CLI for runtime diagram re-render after a Code-tab Save (#4964).
# Global install (NOT a package.json dep) — same pattern as the line above —
# so it preserves the npm10/npm11 lockfile-sync parity that prod `npm ci`
# requires (the constraint documented in lib/c4-constants.ts). The server
# spawns it out-of-process from server/c4-render.ts; it is never imported, so
# vite/esbuild/bundle-require never enter prod deps.
# Pinned to 1.50.0 to MATCH the client renderer @likec4/core/@likec4/diagram@1.50.0
# (package.json) so `export json` emits the exact schema LikeC4Model.create reads.
# Lays out via bundled graphviz-wasm. server/c4-render.ts passes `--no-use-dot`:
# inside a container likec4 otherwise defaults to the native `dot` binary, which
# this image does not have, and exports a model with ZERO views (exit 0, ~1 s).
# With wasm layout an 82-view model takes 4-7 s at 2 CPUs (#8696, measured
# 2026-09-24). The child runs inside bubblewrap (installed below), launched by
# /usr/bin/bash -> choom -> nice -> bwrap -> prlimit -> sh, all from the base
# image (bash, util-linux, coreutils, dash); in production each must resolve
# under /usr or the render refuses to run.
# `--before` bounds the dependency tree to what was published before that date (the pair with the
# version, #9300; recency only, the registry is still trusted at install time). The date must equal
# LIKEC4_BEFORE in plugins/soleur/scripts/render-c4-model.sh; see BUMPING LIKEC4 there. The install
# must be exactly the pinned form on one logical line: c4-likec4-version-pin.test.ts anchors it.
# `--ignore-scripts`: the only install script that runs on linux in the tree is esbuild's postinstall
# (fsevents has one too but is darwin-only), and esbuild runs from its @esbuild/<platform> optional
# dependency without it. Every CI and monitor site carries the
# same flag, so the tree and install mode the tests validate are the tree and install mode shipped.
# Do NOT add it to the claude-code line above: its postinstall places the native binary, and without
# it the CLI reports "claude native binary not installed".
RUN npm install -g likec4@1.60.0 --before=2026-10-16 --ignore-scripts

# vitest for the deploy-time cross-workspace isolation canary probe (#2640).
# ci-deploy.sh `docker exec`s `vitest run --config test/vitest.canary.config.ts`
# inside the canary container before the prod swap; the host has no node and the
# canary image is the only place the real artifact's sandbox can be exercised.
# Global install (NOT a package.json devDep copy) — same pattern as likec4 above.
# KEEP IN SYNC with the lockfile's node_modules/vitest version: the pin is
# asserted by test/dockerfile-vitest-version-pin.test.ts so the canary runs the
# vitest the suite was authored against. `--before` bounds the floating
# transitive tree to the day after vitest 4.1.12's publish date (2026-10-15);
# `--ignore-scripts` matches the likec4 install mode.
RUN npm install -g vitest@4.1.12 --before=2026-10-16 --ignore-scripts

# OpenCode CLI (ADR-349, feat-cloud-harness-sandbox-eligibility): the pinned
# self-hosted binary the sandbox opencode adapter spawns (server/opencode-launcher.ts).
# The npm `opencode-ai` package tops out at the 1.x line, so the pin follows the
# GitHub release asset for the exact probed version instead, SHA256-verified
# against OPENCODE_SHA256 below (the release's SHA256SUMS digest for
# opencode-linux-x64.tar.gz). KEEP IN SYNC with OPENCODE_BINARY_VERSION /
# OPENCODE_BINARY_SHA256 in server/opencode-route-config.ts — asserted by
# test/opencode-binary-pin.test.ts.
ARG OPENCODE_VERSION=2.5.1
ARG OPENCODE_SHA256=44fb9fb3de611c98ea42a1f5b5fc016952044f69afafd392b86f867b64291def
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates \
    && curl -fsSL "https://github.com/anomalyco/opencode/releases/download/v${OPENCODE_VERSION}/opencode-linux-x64.tar.gz" \
       -o /tmp/opencode.tar.gz \
    && echo "${OPENCODE_SHA256}  /tmp/opencode.tar.gz" | sha256sum -c - \
    && mkdir -p /tmp/opencode-extract \
    && tar -xzf /tmp/opencode.tar.gz -C /tmp/opencode-extract \
    && install -m 0755 /tmp/opencode-extract/opencode /usr/local/bin/opencode \
    && rm -rf /tmp/opencode.tar.gz /tmp/opencode-extract /var/lib/apt/lists/* \
    && opencode --version | grep -F "v${OPENCODE_VERSION}"

# Stage 4: Production image with only runtime artifacts
FROM cli-tools AS runner

# CACHE-ORDERING INVARIANT (registry layer cache, reusable-release.yml cache-to=type=inline):
# the heavy installs (claude-code and likec4 in the `cli-tools` ancestor above, then
# apt, gh and playwright below) MUST stay ABOVE the `ENV BUILD_VERSION`/`ENV BUILD_SHA`
# block — BUILD_SHA changes every commit and busts every layer beneath it. Keeping
# these installs above it is what makes them cache hits across releases. Do NOT move
# an `ENV BUILD_*` (or any per-commit-volatile line) above this point. (Recovering
# `npm ci --omit=dev`, which sits below BUILD_SHA, is tracked as #5055.)

# Install git (workspace provisioning) + bubblewrap/socat (Agent SDK sandbox)
# ca-certificates: required for git HTTPS clone — node:24-trixie-slim omits it (#1645)
#
# IMPORTANT: `socat` is load-bearing for the Agent SDK sandbox — not just for
# networking. The SDK's bwrap argv unconditionally includes socat-backed
# HTTP/SOCKS bridge listeners in the sandbox shell script (captured 2026-04-19
# via strace), so without socat ANY sandboxed run fails. With
# `sandbox.failIfUnavailable: true` set in agent-runner.ts (see #2634), the
# agent process refuses to start instead of silently falling back to
# unsandboxed Bash execution. Do NOT remove socat in future cleanups.
#
# `jq` is load-bearing for the content publisher: cron-content-publisher.ts
# spawns scripts/content-publisher.sh (jq x5) which spawns the LinkedIn scripts
# (linkedin-community.sh jq x8). The TR9 migration moved the publisher off the
# GHA runner (jq preinstalled) into this image without porting the dependency,
# so every scheduled post failed with "jq is required but not installed" and
# routed to a per-post fallback issue (e.g. #4858). Do NOT remove jq.
# `openssh-client` is load-bearing for git-data (#5914): git-auth.ts spawns `ssh`
# directly (sshWithPrivateKeyAuth) and via GIT_SSH_COMMAND (gitWithPrivateKeyAuth).
# git only *Recommends* it, so --no-install-recommends silently drops it and every
# Art. 17 git-data erasure reads ENOENT. Guarded by test/dockerfile-runner-ssh-client.test.ts
# and the `git_data_ssh_client=` startup line. Do NOT remove openssh-client.
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates git bubblewrap socat qpdf jq openssh-client libcap2-bin \
    && rm -rf /var/lib/apt/lists/*

# #9600 build-time floor: `safe.bareRepository=explicit` (the agent-env config-carrier pin,
# server/agent-env.ts GIT_CARRIER_ENV_PIN) needs git 2.38 or later and is silently INERT below it, so
# a base-image change that lowers git would reopen the committed-bare-repository carrier with every
# test green. Fail the build instead. The awk END rule fails closed when `git --version` printed nothing
# (a pipeline's status is awk's, and awk exits 0 on empty input). Guarded by
# test/dockerfile-git-version-floor.test.ts.
RUN git --version | awk '{ split($3, v, "."); exit !(v[1] + 0 > 2 || (v[1] + 0 == 2 && v[2] + 0 >= 38)) } END { if (NR == 0) exit 1 }' \
    || { echo "$(git --version 2>&1): git older than 2.38 or unreadable, the safe.bareRepository pin would be inert (#9600)" >&2; exit 1; }

# #13769 build-time PQC runtime floor (ADR-343): require Node >= 24 (client
# TLSSocket.getEphemeralKeyInfo() ML-KEM group reporting), OpenSSL >= 3.5
# (X25519MLKEM768), and Debian Trixie openssh-client advertising
# mlkem768x25519-sha256. Guarded by test/dockerfile-pqc-runtime-floor.test.ts.
RUN set -e; \
    node -p 'process.versions.node + " " + process.versions.openssl' \
      | awk '{ split($1, n, "."); sub(/^v/, "", n[1]); split($2, o, "."); sub(/[^0-9].*/, "", o[2]); ok = (n[1]+0 >= 24 && (o[1]+0 > 3 || (o[1]+0 == 3 && o[2]+0 >= 5))); exit !ok } END { if (NR == 0) exit 1 }' \
      || { echo "PQC runtime floor failed: need node>=24 and openssl>=3.5 (#13769)" >&2; exit 1; }; \
    ssh -Q kex | grep -qx 'mlkem768x25519-sha256' \
      || { echo "PQC runtime floor failed: ssh -Q kex lacks mlkem768x25519-sha256 (#13769)" >&2; exit 1; }

# #9600 agent session identity. The agent env pins GIT_CONFIG_GLOBAL (server/agent-env.ts) so HOME's
# writable ~/.gitconfig is never read; this root-owned, read-only (bound under /usr) identity-only file
# is what it points at, restoring the fallback commit identity the HOME global used to supply. Local
# workspace identity still wins. Identity ONLY: no safe.directory, credential.*, core.*, include, url.*
# or filter.* may ever be added here. The last step proves git derives THIS identity from the file (not an auto-detected host identity).
RUN mkdir -p /usr/local/share/soleur \
    && printf '[user]\n\tname = github-actions[bot]\n\temail = 41898282+github-actions[bot]@users.noreply.github.com\n' > /usr/local/share/soleur/agent.gitconfig \
    && chmod 0644 /usr/local/share/soleur/agent.gitconfig \
    && [ "$(cd / && GIT_CONFIG_GLOBAL=/usr/local/share/soleur/agent.gitconfig GIT_CONFIG_NOSYSTEM=1 git var GIT_AUTHOR_IDENT | sed 's/ <.*//')" = "github-actions[bot]" ]

# #5863 arm F — the mountns-only outer session wrap deliberately carries ZERO
# --unshare-* flags: the vendored inner sandbox unconditionally unshares
# user+pid+net and cannot nest under an outer userns (measured 2026-10-08;
# see knowledge-base/project/plans/archive/20261013-062704-2026-10-08-feat-tenant-fs-isolation-plan.md
# Phase 0). NOTE: the file-cap elevation arm was reverted — released bwrap
# (0.8–0.12) DIES on `real_uid != 0 && has_caps()`; upstream has no file-cap
# support, so a cap'd /usr/bin/bwrap is poison to every bwrap call in the
# container (v0.333.1 canary_sandbox_failed). Elevation arm is a follow-up
# decision (setuid is the only non-userns path upstream supports).

# GitHub CLI (needed by cron-follow-through-monitor gh label/issue commands, event-ship-merge gh pr checkout and the
# agent's sessions). Debian's own package is an older gh (2.46.0 in trixie).
#
# It comes from the package on gh's own release page, checked against GH_DEB_SHA256. Release files stay available, unlike
# the CLI's apt source, which drops old versions: on 2026-07-25 that failed every image build for about 17 hours. So there
# is no fallback to another version: a failure here stops the build and names gh.
#
# gh is updated only for a security fix or a feature we need, and by hand: change both lines together, with the .deb's line
# in the release's gh_<version>_checksums.txt. The session rows take the same package (measure.test.sh), so they show how
# this gh behaves behind the credential broker. test/dockerfile-gh-install.test.ts guards the steps; that version and sha256
# belong together shows only in an image build and in the session rows.
ARG GH_VERSION=2.108.0
ARG GH_DEB_SHA256=76a64c047e63e296c7dc193ec56918dd852b6da8f1dbeeab5e60eb1faed01b7f
RUN deb="/tmp/gh_${GH_VERSION}_linux_amd64.deb" \
    && { apt-get update && apt-get install -y --no-install-recommends curl \
         && curl --proto '=https' -fsSL --retry 5 --retry-all-errors -m 120 -o "$deb" \
            "https://github.com/cli/cli/releases/download/v${GH_VERSION}/${deb##*/}" \
         && echo "${GH_DEB_SHA256}  $deb" | sha256sum -c - \
         && apt-get install -y --no-install-recommends "$deb" \
         && gh --version | grep -F "gh version ${GH_VERSION} "; } \
       || { echo "::error::SOLEUR_GH_INSTALL_FAILED requested=${GH_VERSION}: the GitHub CLI package failed to install or has another version"; exit 1; } \
    && echo "SOLEUR_GH_INSTALLED version=$(gh --version | head -1)" \
    && rm -rf "$deb" /var/lib/apt/lists/*

# Playwright Chromium system deps + browser binary (TR9 PR-11).
# Baked at image-build time — bwrap sandbox blocks apt at handler runtime.
# Version pinned to @playwright/mcp@0.0.75's playwright-core (#5199: the prod
# image runs ONLY cron-ux-audit's Playwright MCP, whose playwright-core is
# 1.61.0-alpha-1778188671000 — this bakes the matching Chromium revision so the
# firewalled cron never needs a runtime browser download, registry.npmjs.org and
# the CDN both being off the egress allowlist). The e2e suite's @playwright/test
# (^1.58.2, satisfies next's peerOptional) runs in CI, NOT this image, so its
# Chromium revision is irrelevant here. @playwright/mcp is a runtime dep (baked
# via npm ci --omit=dev); only the browser binary + system libs persist here.
# Kept in lockstep with package.json + package-lock.json by
# test/playwright-mcp-version-pin.test.ts.
RUN npx playwright@1.61.0-alpha-1778188671000 install --with-deps chromium

# Stage 3 KB semantic weights (#13311, ADR-337): fetch SHA256-verified
# Xenova/all-MiniLM-L6-v2 (~22.59 MiB, Apache-2.0) at image-build time and bake
# read-only under /usr/local/share/soleur/models/ (inside agent-outer-wrap's
# /usr ro-bind). Kept ABOVE WORKDIR /app and ARG BUILD_VERSION/BUILD_SHA per
# CACHE-ORDERING INVARIANT so the model layer stays cached across releases and
# runner installs run in parallel with the builder stage.
COPY scripts/bake-kb-semantic-weights.mjs /tmp/kb-bake/scripts/bake-kb-semantic-weights.mjs
COPY lib/kb-semantic/embedder.mjs lib/kb-semantic/paths.mjs lib/kb-semantic/NOTICE /tmp/kb-bake/lib/kb-semantic/
RUN node /tmp/kb-bake/scripts/bake-kb-semantic-weights.mjs /usr/local/share/soleur/models && rm -rf /tmp/kb-bake

# Multi-provider external skill packs (#14052, ADR-347): hydrate SHA256-verified,
# markdown-only, feedback-stripped upstream provider packs at image-build time
# and bake read-only (0555/0444, root-owned) under /usr/local/share/soleur/providers/
# (inside agent-outer-wrap's /usr ro-bind; zero runtime egress). Kept ABOVE
# WORKDIR /app and ARG BUILD_VERSION/BUILD_SHA per CACHE-ORDERING INVARIANT so
# this layer stays cached across releases unless providers.lock.json or
# sync-providers.mjs changes (both are copied in below).
COPY _plugin-vendored/providers.lock.json /tmp/providers-bake/providers.lock.json
COPY _plugin-vendored/scripts/sync-providers.mjs /tmp/providers-bake/sync-providers.mjs
RUN node /tmp/providers-bake/sync-providers.mjs hydrate \
      --dest /usr/local/share/soleur/providers \
      --lock /tmp/providers-bake/providers.lock.json \
    && chmod -R a+rX,a-w /usr/local/share/soleur/providers \
    && rm -rf /tmp/providers-bake

# git-lfs for /usr/local/lib/soleur/lfs-get only (PR-3e of #11637). It stays off PATH so sessions without the broker do
# not change. Debian's postinst writes a required `filter.lfs` to the system config; with the binary off PATH that
# filter breaks every checkout of a repository that uses LFS, so the build fails if any `filter.*` is left.
# Runs after the last apt step, so nothing later can put either back. Guarded by test/dockerfile-git-lfs.test.ts.
RUN apt-get update && apt-get install -y --no-install-recommends git-lfs && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /usr/local/lib/soleur/git-lfs && mv /usr/bin/git-lfs /usr/local/lib/soleur/git-lfs/git-lfs \
    && { git config --system --remove-section filter.lfs || true; } \
    && [ -z "$(git config --system --get-regexp '^filter\.')" ] && [ -z "$(git config --global --get-regexp '^filter\.')" ] \
    && ! command -v git-lfs && test -s /usr/share/doc/git-lfs/copyright \
    && /usr/local/lib/soleur/git-lfs/git-lfs version | grep -q '^git-lfs/3\.6\.1 '
COPY --chmod=0755 infra/lfs-get.sh /usr/local/lib/soleur/lfs-get

WORKDIR /app
ENV NODE_ENV=production
ENV PORT=3000

# Version injected at build time for /health endpoint verification
ARG BUILD_VERSION=dev
ENV BUILD_VERSION=$BUILD_VERSION

# Git commit SHA injected at build time for /health endpoint verification.
# Asserted post-deploy by web-platform-release.yml against
# ${{ needs.resolve-target.outputs.head_sha }} to catch bad-tag → bad-image
# associations (#3409). It was `${{ github.sha }}` until the deploy chain moved
# onto the workflow_run arm (#5806, ADR-217), where `github.sha` is the default
# branch head rather than the SHA CI verified — `resolve-target` carries the
# authoritative one.
ARG BUILD_SHA=dev
ENV BUILD_SHA=$BUILD_SHA

# Production dependencies only
COPY package.json package-lock.json ./
RUN npm ci --omit=dev

# The global CLI is installed without a lockfile, so nothing checks what npm served. `npm ci` did check the project's copy, and both
# must be the same binary (#14551). A missing file fails too. Run by test/claude-pin-lockstep.test.ts.
RUN set -eu; \
    locked="$(sha256sum < /app/node_modules/.bin/claude)"; \
    global="$(sha256sum < /usr/local/bin/claude)"; \
    [ "$locked" = "$global" ] || { echo "the global claude is not the binary in package-lock.json" >&2; exit 1; }

# Build-time assertion that lazy-imported runtime deps resolve in the runner image's
# node_modules. Catches future regressions where a Dockerfile edit (npm prune, prod
# re-copy, devDependencies migration) strips pdfjs-dist or sharp from the runner stage,
# which would otherwise be swallowed by try/catch in pdf-text-extract.ts /
# kb-preview-metadata.ts and surface only as a WARN Sentry breadcrumb in production.
# pdfjs-dist is a direct dep (apps/web-platform/package.json); sharp is transitive via
# Next.js — if Next ever drops it, this assertion fires loudly instead of breaking
# kb-share image previews silently.
# See #3422 / Ref #3410.
RUN node -e "require.resolve('pdfjs-dist/legacy/build/pdf.mjs'); require.resolve('pdfjs-dist/legacy/build/pdf.worker.mjs'); require.resolve('sharp'); require.resolve('@huggingface/transformers')"

# Next.js build output + public assets (icons, service worker)
COPY --from=builder /app/public ./public
COPY --from=builder /app/.next ./.next

# Compiled custom server
COPY --from=builder /app/dist/server ./dist/server

# Founder legal-text registry (#12011 PR-C, ADR-319). The bundle above holds no texts: dist/server is only the esbuild output, and
# server/legal-acceptance/canonical.ts resolves `<cwd>/server/legal-acceptance/texts` when the directory next to the module
# does not exist (cwd is /app). Copied byte for byte, so `sha256sum <file>` stays equal to the recorded text_hash.
# Asserted by test/legal-acceptance/registry-embedding.test.ts.
COPY --from=builder /app/server/legal-acceptance/texts ./server/legal-acceptance/texts

# Faithful sandbox canary payload + captured-argv fixture (#5875 / ADR-079).
# Baked into the image so ci-deploy.sh can `docker exec <canary> node
# /app/scripts/sandbox-canary.mjs --replay` against the LOADED profile — the
# host has no node, and the replay path is pure JS (reads the fixture, spawns
# bwrap) with no runtime TypeScript/SDK dependency. The fixture is version-
# consistent with this image's SDK because both are baked at build time.
COPY --from=builder /app/scripts/sandbox-canary.mjs ./scripts/sandbox-canary.mjs
# GitHub App key acceptance probe (#8609): ci-deploy.sh `docker exec`s it in the canary before the
# swap and the boot path in the booted container. Standalone node:crypto + fetch, like the canary.
COPY --from=builder /app/scripts/github-app-key-probe.mjs ./scripts/github-app-key-probe.mjs
# Dual-App drift-guard manifests (ADR-350): cron-github-app-drift-guard.ts reads committed manifests at runtime.
COPY --from=builder /app/infra/github-app-manifest.json ./infra/github-app-manifest.json
COPY --from=builder /app/infra/github-app-customer-manifest.json ./infra/github-app-customer-manifest.json
# Stage 3 KB semantic (#13311, ADR-337): 4-file offline-core mirror (loaded via
# native Node ESM import(pathToFileURL) so dist/server and .next/server share
# one vectorMatrixLru) plus weight-free canary probe. Never copy bake-kb-semantic-weights.mjs.
COPY --from=builder /app/lib/kb-semantic ./lib/kb-semantic
COPY --from=builder /app/scripts/kb-semantic-canary-probe.mjs ./scripts/kb-semantic-canary-probe.mjs
COPY --from=builder /app/infra/sandbox-canary-argv.json ./infra/sandbox-canary-argv.json

# Per-dispatch egress forwarder (#9534, fix #9952): spawnEgressForwarder()
# resolves server/egress-forwarder.ts › forwarderPath() to
# process.cwd()/infra/egress-forwarder.mjs — cwd is /app here. The
# /opt/soleur/host-scripts/ copy below serves cloud-init extraction only;
# without this line an entitled session's spawn hits ENOENT and degrades to
# zero egress (fail-closed, silent).
COPY --from=builder /app/infra/egress-forwarder.mjs ./infra/egress-forwarder.mjs

# The egress chain hook bundle (PR-3b2 of #11637), built in the builder stage above; server/egress-chain.ts spawns it as
# process.cwd()/infra/egress-hook.mjs only for a session whose chain the B-1 seam admits (none until PR-3c).
COPY --from=builder /app/infra/egress-hook.mjs ./infra/egress-hook.mjs
# The bundle inlines `graphql` (#14892) and esbuild drops its notice, so its MIT licence text ships beside it.
COPY --from=builder /app/node_modules/graphql/LICENSE ./infra/egress-hook.graphql.LICENSE

# OpenCode sibling broker supervisor/sidecar & pinned native plugin bundles (Stage-2 PR C, #14404, CTO T43).
# Supervisor/sidecar run exclusively inside sibling container `soleur-opencode-broker` (UID/GID 1002:1002);
# plugin + .sha256 live under /usr/local/share/soleur (inside bwrap's /usr ro-bind).
COPY --from=builder --chown=0:0 --chmod=0555 /app/infra/opencode-broker-supervisor.mjs /app/infra/opencode-broker-supervisor.mjs
COPY --from=builder --chown=0:0 --chmod=0555 /app/infra/opencode-broker-sidecar.mjs /app/infra/opencode-broker-sidecar.mjs
COPY --from=builder --chown=0:0 --chmod=0444 /app/infra/opencode-broker-plugin.mjs /usr/local/share/soleur/opencode-broker-plugin.mjs
COPY --from=builder --chown=0:0 --chmod=0444 /app/infra/opencode-broker-plugin.sha256 /usr/local/share/soleur/opencode-broker-plugin.sha256

# The egress credential injector binary (PR-3b2 of #11637, CTO R17), sha256-checked twice (the fetch script before
# the build, the egress-injector-verified stage inside it). The hook spawns it by this absolute constant only.
COPY --from=egress-injector-verified --chown=0:0 --chmod=0755 /out/egress-injector /app/bin/egress-injector

# Cross-workspace isolation canary payload (#2640). Three exact files — the
# deterministic direct-bwrap tier of test/sandbox-isolation.test.ts runs inside
# the canary via `docker exec … vitest run` (SOLEUR_ISOLATION_TIERS=direct keeps
# the live-API query tier out of the deploy path). `vitest.canary.config.ts` is
# a minimal standalone config because the repo vitest.config.ts loads files
# that stay pruned from the image. Each is re-included from the `test/` prune by
# an exact-path .dockerignore bang — no `!test/` directory bang (it cascades).
COPY --from=builder /app/test/sandbox-isolation.test.ts ./test/sandbox-isolation.test.ts
COPY --from=builder /app/test/helpers/sandbox-isolation-fixtures.ts ./test/helpers/sandbox-isolation-fixtures.ts
COPY --from=builder /app/test/vitest.canary.config.ts ./test/vitest.canary.config.ts

# The vitest config bundler (`configLoader: bundle`, the default) writes its
# intermediate .mjs to the nearest node_modules/.vite-temp before importing it
# (fallback: the config's own dir — /app/test, root-owned, EACCES). The
# deploy-time probe `docker exec`s vitest as USER soleur with /app and
# /app/test root-owned, and /app/package.json is type:module so the ESM
# temp-write path is taken — without a baked soleur-writable .vite-temp the
# probe dies at "failed to load config" before collecting a single test
# (v0.335.5 prod verdict, #9860). Must come after `npm ci --omit=dev`, which
# recreates node_modules/ wholesale.
RUN install -d -o 1001 -g 1001 -m 0755 /app/node_modules/.vite-temp

# #5863 outer-wrap canary arm: the self-authored outer mount-table fixture
# (pinned to buildOuterWrapArgv output by the Guard-2 test) plus the shared
# isolation payload --replay-outer pipes into `bash -s` inside the wrap.
COPY --from=builder /app/infra/agent-outer-wrap-argv.json ./infra/agent-outer-wrap-argv.json
COPY --from=builder /app/scripts/tenant-isolation-inner-probe.sh ./scripts/tenant-isolation-inner-probe.sh

# Shared nested-userns seccomp filter + bwrap shim (#8752). The Agent SDK owns
# the bwrap argv (fd-passing contract is set in stone in the vendored binary),
# so the shim at /usr/local/bin wraps every SDK spawn: the admin settings file
# below names it as the sandbox binary (why PATH order is not enough:
# server/agent-shim-enforcement.ts). It closes
# inherited fds not referenced by the argv, injects the committed filter via
# --add-seccomp-fd, then execs the real /usr/bin/bwrap. The C4 render path
# spawns /usr/bin/bwrap by absolute path (bypassing the shim) and opens this
# same artifact itself on fd 9. SOLEUR_BWRAP_SECCOMP_BPF (consumed by both
# wrappers) defaults to the /app/infra path baked here; overriding it to a
# stale/wrong artifact is a deliberate escape hatch for diagnosis only.
COPY --from=builder /app/infra/bwrap-userns-clone3-deny.bpf ./infra/bwrap-userns-clone3-deny.bpf
# #10455 (a): the AF_UNIX-deny variant, selected per no-egress session (runtime flag agent-sandbox-unix-deny) via SOLEUR_BWRAP_SECCOMP_BPF.
COPY --from=builder /app/infra/bwrap-userns-clone3-unixdeny.bpf ./infra/bwrap-userns-clone3-unixdeny.bpf
COPY --from=builder --chmod=0755 /app/infra/bwrap-shim/bwrap /usr/local/bin/bwrap
# Root-owned and read-only, so nothing the server runs can point the CLI at another sandbox binary. Asserted after `USER soleur`
# below, again at every session start (server/agent-shim-enforcement.ts), and in the docker suite.
# The directory comes first: a COPY that has to create it gives it the file's 0444 too, and then the server's uid cannot open the file.
RUN install -d -o root -g root -m 0755 /etc/claude-code
COPY --from=builder --chmod=0444 /app/infra/claude-managed-settings.json /etc/claude-code/managed-settings.json

# Deploy-time SDK Bash smoke probe (#10453, ADR-079 addendum 2026-10-19). ci-deploy.sh `docker exec`s it in the CANARY
# container (SMOKE=1, under `env -i`) to run two real wrapped Bash calls through the real Agent SDK, the shim above and the
# production sandbox config. Plain ESM with no build step; it needs only the SDK already in node_modules. An image that
# predates this line is reported as `smoke_infra_error reason=probe_absent` (never a rollback). Its literal sandbox config
# is pinned to the production builder by test/sdk-bash-probe-parity.test.ts. The exact-path bang in .dockerignore is the
# second half of this line.
COPY --from=builder /app/infra/lib/sdk-bash-probe.mjs ./infra/lib/sdk-bash-probe.mjs
# The resolver bundle built above; web-bash-synthetic.sh `docker exec`s it in the RUNNING container (full container env, so the
# live flag read works) before the `env -i` probe exec. No .dockerignore bang: it is produced inside the builder stage.
COPY --from=builder /app/infra/lib/resolve-sandbox-selector.mjs ./infra/lib/resolve-sandbox-selector.mjs

# Config file (compiled from .ts to .mjs to avoid TypeScript dep at runtime)
COPY --from=builder /app/next.config.mjs ./next.config.mjs

# Plugin baked at build time from the vendored copy in the build context (#3045).
# Source tree is plugins/soleur, vendored to apps/web-platform/_plugin-vendored
# by reusable-release.yml's "Vendor plugin into build context" step before docker build.
# The bind-mount /mnt/data/plugins/soleur is seeded from this path by ci-deploy.sh
# via `docker cp <ephemeral>:/opt/soleur/plugin/. /mnt/data/plugins/soleur/`.
COPY _plugin-vendored /opt/soleur/plugin
# Build-time provider hydrator is baked above; keep it out of the runtime plugin tree (mirrors bake-kb-semantic-weights.mjs).
RUN rm -f /opt/soleur/plugin/scripts/sync-providers.mjs

# Fresh-host bootstrap scripts + hooks template baked for cloud-init extraction (#5921).
# These 22 scripts + hooks.json.tmpl were REMOVED from cloud-init.yml write_files: as
# base64 blobs they pushed the rendered Hetzner user_data to ~282 KB, ~8.6x over the
# 32,768-byte cap. cloud-init.yml now `docker cp`s them out of this dir at first boot
# (the same idiom as the plugin-seed above), verifies a combined content-hash, and
# installs each with an authoritative mode. Boot integrity: server.tf computes
# host_scripts_content_hash over local.host_script_files (this exact set) at plan time
# and the extraction stub re-verifies it before install — a stale/mis-built image aborts
# the boot loudly. KEEP THIS LIST IN LOCKSTEP with local.host_script_files in server.tf
# (cloud-init-user-data-size.test.ts asserts the two sets are identical).
COPY --from=builder \
  /app/infra/ci-deploy.sh \
  /app/infra/ci-deploy-wrapper.sh \
  /app/infra/cat-deploy-state.sh \
  /app/infra/canary-bundle-claim-check.sh \
  /app/infra/disk-monitor.sh \
  /app/infra/resource-monitor.sh \
  /app/infra/container-restart-monitor.sh \
  /app/infra/container-restart-monitor.service \
  /app/infra/container-restart-monitor.timer \
  /app/infra/infra-config-apply.sh \
  /app/infra/infra-config-install.sh \
  /app/infra/cat-infra-config-state.sh \
  /app/infra/cron-egress-nftables.sh \
  /app/infra/cron-egress-resolve.sh \
  /app/infra/cron-egress-alarm.sh \
  /app/infra/cron-egress-allowlist.txt \
  /app/infra/cron-egress-allowlist-cidr.txt \
  /app/infra/cron-egress-firewall.service \
  /app/infra/cron-egress-resolve.service \
  /app/infra/cron-egress-resolve.timer \
  /app/infra/cron-egress-alarm@.service \
  /app/infra/cron-egress-postapply-assert.sh \
  /app/infra/egress-gateway-squid.conf \
  /app/infra/egress-auth-helper.sh \
  /app/infra/egress-deny-cidrs.txt \
  /app/infra/egress-gateway-bootstrap.sh \
  /app/infra/egress-forwarder.mjs \
  /app/infra/cron-egress-enforce-probe.sh \
  /app/infra/hooks.json.tmpl \
  /app/infra/journald-soleur.conf \
  /app/infra/soleur-host-bootstrap.sh \
  /app/infra/cosign-trusted-root.json \
  /app/infra/soleur-doppler-fetch.sh \
  /app/infra/vector.toml \
  /app/infra/seccomp-bwrap.json \
  /app/infra/apparmor-soleur-bwrap.profile \
  /app/infra/orphan-reaper.sh \
  /app/infra/orphan-reaper.service \
  /app/infra/orphan-reaper.timer \
  /app/infra/99-bwrap-userns.conf \
  /app/infra/core-pattern-harden.sh \
  /app/infra/bwrap-userns-sysctl.service \
  /app/infra/web-private-nic-guard.sh \
  /app/infra/web-private-nic-guard.service \
  /app/infra/web-private-nic-guard.timer \
  /app/infra/web-bash-synthetic.sh \
  /app/infra/web-bash-synthetic.service \
  /app/infra/web-bash-synthetic.timer \
  /app/infra/sdk-bash-verdict.sh \
  /app/infra/host-kernel-marker.sh \
  /app/infra/host-kernel-marker.service \
  /app/infra/host-kernel-marker.timer \
  /app/infra/web-zot-consumer-probe.sh \
  /app/infra/web-zot-consumer-probe.service \
  /app/infra/web-zot-consumer-probe.timer \
  /app/infra/web-git-data-probe.sh \
  /app/infra/web-git-data-probe.service \
  /app/infra/web-git-data-probe.timer \
  /app/infra/web-probe-envwrite.sh \
  /app/infra/inngest-consumer-probe.sh \
  /app/infra/inngest-consumer-probe.service \
  /app/infra/inngest-consumer-probe.timer \
  /app/infra/inngest-registry-probe.sh \
  /app/infra/workspaces-luks-provision.sh \
  /app/infra/workspaces-luks-reopen.sh \
  /app/infra/workspaces-luks-reopen.service \
  /app/infra/workspaces-luks-reopen.timer \
  /app/infra/workspaces-luks-reopen-failure.service \
  /app/infra/workspaces-luks-emit.sh \
  /app/infra/luks-monitor.sh \
  /app/infra/luks-monitor.service \
  /app/infra/luks-monitor.timer \
  /app/infra/webhook-tls.conf.tmpl \
  /app/infra/soleur-webhook-tls.sh \
  /app/infra/soleur-webhook-tls.service \
  /app/infra/soleur-webhook-tls-health.service \
  /app/infra/soleur-webhook-tls-health.timer \
  /opt/soleur/host-scripts/
RUN chown -R 1001:1001 /opt/soleur

# File-cap audit, AFTER every install layer. Fail-closed: ANY file-cap'd
# binary aborts the build. Two reasons it stays with the setcap reverted:
#   1. released bwrap refuses to run when it carries file caps (see the
#      comment above), so a stray cap grant on bwrap — from a base-image or a
#      transitive package — would silently break every sandbox invocation;
#   2. with SYS_ADMIN out of the bounding set a cap'd binary is inert today,
#      but it becomes an escalation carrier the moment any elevation arm
#      lands — keep the invariant "zero file-cap'd binaries" instead.
RUN set -e; \
    all="$(getcap -r /)"; \
    [ -z "$all" ] || { echo "FATAL: unexpected file-cap binaries: $all" >&2; exit 1; }

# Non-root user (UID 1001 avoids collision with node:24-trixie-slim's built-in node user at UID 1000)
# With GIT_DATA_STORE_ENABLED=true a workspace's working tree lives at <WORKTREE_ROOT>/<id>, and WORKTREE_ROOT
# defaults to /var/lib/soleur/worktrees (server/worktree-root-default.ts). On prod/first-boot hosts (#13365,
# R-PR3-CLAUDE-MOUNT), /var/lib/soleur/worktrees and /home/soleur/.claude are bind-mounted from disjoint
# sibling directories on the host LUKS volume (/mnt/data/worktrees/<gen>/worktrees and
# /mnt/data/worktrees/<gen>/claude). Pre-creating, chowning to 1001:1001, and chmod 0700 on
# /home/soleur/.claude and /home/soleur/.claude/projects ensures local/dev runs stay writable and private
# while keeping /var/lib/soleur root-owned (egress-token mount). git-data-flag-precheck.sh gates the flip
# on the exact mkdir/chown commands for /var/lib/soleur/worktrees.
# Sibling broker account (UID/GID 1002:1002, CTO T43) uses `-u`/`-g` so the app user `soleur` remains the sole
# `--uid 1001` line matched by `infra/sandbox-masked-proc-docker.test.sh` USER_DRIFT.
RUN groupadd --gid 1002 --system soleur-broker \
    && useradd --no-log-init -u 1002 -g 1002 --system --shell /usr/sbin/nologin soleur-broker \
    && useradd --no-log-init --uid 1001 -m soleur \
    && chown -R soleur:soleur .next \
    && mkdir -p /var/lib/soleur/worktrees \
    && chown 1001:1001 /var/lib/soleur/worktrees \
    && mkdir -p /var/lib/soleur/opencode-telemetry-outbox \
    && chown 1001:1001 /var/lib/soleur/opencode-telemetry-outbox \
    && mkdir -p /home/soleur/.claude/projects \
    && chown -R 1001:1001 /home/soleur/.claude \
    && chmod 0700 /home/soleur/.claude /home/soleur/.claude/projects
USER soleur
# An image whose Claude CLI would not start the bwrap shim must not build. Runs as the server's own uid: it must be able to read the
# file. infra/sandbox-masked-proc-docker.test.sh extracts this RUN and has one red row for each check.
RUN set -eu; d=/etc/claude-code; f="$d/managed-settings.json"; \
    test "$(id -u)" = 1001; \
    test "$(cat "$f")" = '{"sandbox":{"bwrapPath":"/usr/local/bin/bwrap"}}'; \
    test "$(stat -c %u:%g:%a "$f")" = 0:0:444; \
    test "$(stat -c %u:%g:%a "$d")" = 0:0:755; \
    test "$(ls -A "$d")" = managed-settings.json; \
    grep -q 'bwrap-shim:' /usr/local/bin/bwrap; test -x /usr/local/bin/bwrap; \
    test -x /usr/bin/socat
# The unflushed-work executor (ADR-358, #12870): ci-deploy.sh runs this bundle in a one-shot container of the serving image. An image
# whose bundle does not load, or whose git cannot take a snapshot, must not build. Runs as the server's own uid.
RUN test "$(node dist/server/worktree-flush.cjs self-test)" = WORKTREE_FLUSH_SELF_TEST_OK
# Both the agent's git and the server's host-side git (server/host-git.ts) read the identity in
# /usr/local/share/soleur/agent.gitconfig (#9600; host-side git runs with HOME set to a temp dir). This HOME global
# identity is kept equal to it for any other process in the image (asserted in test/dockerfile-git-version-floor.test.ts).
RUN git config --global user.name "github-actions[bot]" \
    && git config --global user.email "41898282+github-actions[bot]@users.noreply.github.com"
# The gh a session runs is /usr/bin/gh and has the version checked above: no later step put another version in its place or one before it on PATH.
RUN { test "$(command -v gh)" = /usr/bin/gh && gh --version | grep -F "gh version ${GH_VERSION} "; } \
    || { echo "::error::SOLEUR_GH_REPLACED expected=${GH_VERSION} found=$(command -v gh)"; exit 1; }

EXPOSE 3000

# Health check (uses Node.js fetch -- no additional binary needed)
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD node -e "fetch('http://localhost:3000/health',{signal:AbortSignal.timeout(4_000)}).then(r=>{if(!r.ok)process.exit(1)}).catch(e=>{console.error(e.message);process.exit(1)})"

CMD ["node", "dist/server/index.cjs"]
