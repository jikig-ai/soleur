---
title: "ci: pull BuildKit and the node base image from mirror.gcr.io (digest-pinned), not anonymous Docker Hub"
type: fix
date: 2026-12-16
slug: ci-eliminate-unauthenticated-docker-hub-pulls
branch: feat-one-shot-14288-dockerhub-pulls
issue: 14288
closes: 14288
priority: p2
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# ci: pull BuildKit and the node base image from mirror.gcr.io (digest-pinned), not anonymous Docker Hub

## Enhancement Summary

**Deepened on:** 2026-12-16
**Sections enhanced:** 9 (Research Insights, Phase 4, Phase 4b, Guard Contract, Encryption Posture,
Observability, Technical Considerations, Acceptance Criteria, Test Scenarios)
**Agents used:** general-purpose verify-the-negative/attribution pass, soleur:engineering:review:security-sentinel,
soleur:engineering:review:test-design-reviewer, soleur:engineering:cto (rulings T1, T2, tag amendment).
Context7 was unavailable (monthly quota); the action's inputs were read from its pinned `action.yml` instead.

### Key Improvements

1. Guard 1 is step-scoped with an indentation-aware boundary, split into a synthetic-fixture unit suite
   and an always-on live suite, with 23 mutation rows, six must-PASS shapes and a checker-mutant audit.
2. The cache A/B script no longer runs `docker login` (a fresh config can write the token into the OS
   keyring); it uses a ghcr-only credential helper in a script-owned scratch dir, `git archive` contexts,
   a digest-pinned `--cache-from`, a foreground timeout, ordered single-run cleanup, and refuses CI.
3. A broken cache import is now an error (exit 3), not INCONCLUSIVE; AC12's log grep strips GitHub's
   line prefixes so it can match.
4. The discoverability probe is a 2-second public API read instead of a test suite (4.7 cap).

### New Considerations Discovered

- The tag in a `name:tag@digest` pin is ignored for content (Measurement 7), so the runbook must
  confirm tag/digest agreement with `imagetools inspect` at rotation time.
- The pinned `setup-buildx-action` still accepts the deprecated `config` / `config-inline` aliases of
  the buildkitd config inputs (Measurement 6); Guard 1 forbids them too.
- Mirror blobs are served from `mirror.gcr.io` itself (no third-party redirect host).

## Overview

A merge-queue run of the required `web-platform-build` leg (it feeds the required `test` aggregator)
failed when the shared GitHub-hosted runner's egress IP hit Docker Hub's anonymous rate limit while
`docker/setup-buildx-action` bootstrapped its BuildKit container (`moby/buildkit:buildx-stable-1`,
`toomanyrequests` from `registry-1.docker.io`, run 49905621011). The same anonymous Docker Hub pulls
sit on the release path: every `docker/setup-buildx-action` step in the repo (four of them) and the
three `FROM node:24-trixie-slim@sha256:…` lines of `apps/web-platform/Dockerfile`.

This plan moves both pulls to `mirror.gcr.io` — Google's anonymous, credential-free Docker Hub
mirror — keeping the exact same content by keeping the exact same digests:

- every `docker/setup-buildx-action` step keeps the `docker-container` driver and gains
  `driver-opts: image=mirror.gcr.io/moby/buildkit:v0.35.2@sha256:806a47f6…` (the BuildKit release that
  `buildx-stable-1` resolves to today, so no BuildKit version changes at merge);
- the three Dockerfile `FROM` lines become `mirror.gcr.io/library/node:24-trixie-slim@sha256:83079001…`
  (digest unchanged), and every pin-census site and parity test moves with them;
- two regression guards make a future hand-rotation that reverts to the bare Docker Hub form go red;
- an ADR and a C4 edit record the new external build-input source.

`web-platform-build` stays secret-free and fork-safe: `mirror.gcr.io` serves manifests and blobs with
no `Authorization` header at all (measured, below).

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Research Reconciliation — Spec vs. Codebase

| Issue claim | Codebase reality (measured 2026-12-16) | Plan response |
|---|---|---|
| Dockerfile has two Docker Hub FROMs (`deps`, `cli-tools`) | Three: `deps` (line 3), `egress-injector-verified` (line 68), `cli-tools` (line 79) | All three move (CTO R1). |
| Three `setup-buildx-action` steps (ci, release, inngest bundle) | Four: also `.github/workflows/egress-chain-measure.yml:161`, path-gated on `apps/web-platform/Dockerfile`, so THIS PR triggers it | Included (CTO R4). |
| ci.yml should use `driver: docker` | Proposed fix, not an AC. The AC is "no longer pulls `moby/buildkit` from `registry-1.docker.io`, remains secret-free" | CTO R3 ruled docker-container + mirror pin (builder parity with the release this leg exists to mirror). Override surfaced as an `operator (scope)` row in decision-challenges.md. |
| Existing pin tests stay green (`reusable-release-push-failed-marker`, `c4-likec4-version-pin`, `ci-draft-light`) | `c4-likec4-version-pin.test.ts:237` `NODE_DIGEST_FROM` and five more anchors go RED on the mirror prefix (census below); the two shell tests do not touch the buildx step | Every anchor is edited in the same PR (Phase 3). |
| A mirror digest may differ from Docker Hub | Identical OCI index digest on docker.io, mirror.gcr.io and public.ecr.aws for both images | Digest unchanged; mirror is a transport change only. |

## Research Insights

### Premise Validation (Phase 0.6)

#14288 is OPEN (parent-verified; collision gate found no same-scope PR; draft PR #14289 is this
branch). Cited files exist on this branch as described. #7288 (digest rotation, OPEN) and #13319 (C4:
egress gateway squid pull from Docker Hub, OPEN) are related and stay open. No cited premise is stale.
ADR corpus grep (`docker hub|mirror.gcr|setup-buildx|docker-container driver|buildkit`) hits ADR-096
(zot), ADR-299 (release cache is an inline registry cache), ADR-325 (iron-proxy via Docker Hub);
none decides the base-image or BuildKit source, and none rejects a mirror.

### Property List (Phase 0.6b)

- P1. The required `web-platform-build` leg cannot fail on Docker Hub's anonymous rate limit.
- P2. The release image build (`reusable-release.yml`) and the other buildx builds cannot fail on it either.
- P3. The image content is unchanged (same base digest, same BuildKit release), so the release's inline
  cache keeps hitting and the deploy host does not re-pull layers (the v0116-1 failure).
- P4. `web-platform-build` stays secret-free and works on fork PRs.
- P5. A future digest rotation (#7288) cannot silently reintroduce the Docker Hub form.

### Cut List (Phase 0.6b)

- Docker Hub PAT / `docker/login-action` in ci.yml → buys P1 → rejected by the issue itself (breaks P4); not researched.
- Self-maintained `ghcr.io/jikig-ai/*` mirror workflow → buys P1/P2 → `mirror.gcr.io` already buys them with zero new machinery (CTO R1).
- Automatic `docker.io` fallback → buys nothing P1–P5 need, reintroduces the throttle (CTO R9).
- `driver: docker` for ci.yml → buys P1 → the pinned mirror image already buys P1 for that leg and keeps builder parity with the release (CTO R3).

### Measurements (each with the command that produced it)

1. **Digest identity across registries** — anonymous registry HTTP API HEAD (scratchpad helper
   `regprobe.sh <host> <repo> <ref>`, bearer-challenge aware):
   - `library/node@sha256:83079001d4ca6bf276035aa1c7b819b9542fc87a858a4fdc52ccc014bbf92143` → HTTP 200, same
     `Docker-Content-Digest`, `application/vnd.oci.image.index.v1+json` on `registry-1.docker.io`,
     `mirror.gcr.io` and `public.ecr.aws/docker/library/node`.
   - `moby/buildkit:buildx-stable-1` → `sha256:806a47f64ca083ba5729962932a9a5221cce2caf09948e20e671161835091f0c`
     on both `registry-1.docker.io` and `mirror.gcr.io`; `moby/buildkit:v0.35.2` resolves to the same digest.
     `ghcr.io/moby/buildkit` and `public.ecr.aws/{moby,docker/moby}/buildkit` → 404 (only a third-party
     `public.ecr.aws/vend/moby/buildkit` carries it).
2. **Credential-free access** — `curl` with `HOME=/nonexistent`, no `Authorization` header: the
   linux/amd64 manifest and a ranged GET of layer 0 return `206` for both
   `mirror.gcr.io/library/node` and `mirror.gcr.io/moby/buildkit` (addresses the
   "anonymous pull confirmed on cached creds" false-confirm class,
   `knowledge-base/project/learnings/integration-issues/2026-07-05-plan-live-confirmed-anonymous-registry-pull-is-a-cached-creds-false-confirm.md`).
3. **Builder from the mirror** — `docker buildx create --driver docker-container --driver-opt
   image=mirror.gcr.io/moby/buildkit:v0.35.2@sha256:806a47f6… --bootstrap` → `BuildKit version: v0.35.2`
   (this is the exact call `setup-buildx-action` makes with `driver-opts`).
4. **Cache-key stability across the registry hostname (P3)** — with that builder and `--driver-opt
   network=host`: build `FROM node:24-trixie-slim@sha256:X` + `RUN date +%s%N > /stamp`, push to a local
   `registry:2` with `--cache-to type=inline`; `docker buildx prune -af`; build the same Dockerfile with
   `FROM mirror.gcr.io/library/node:24-trixie-slim@sha256:X` and `--cache-from type=registry,ref=…:latest`
   → `importing cache manifest`, `[2/2] RUN … CACHED`, and the top layer digest of both pushed images is
   the identical `sha256:520abe9c137ee4f04682149571e211062c2670b3491e5232a2e9f278049056ae`. BuildKit keys a
   source op on the manifest digest + platform and the config's layer chainID, not the registry name.
5. **PQC transit** — `openssl s_client -groups X25519MLKEM768 -tls1_3 -connect mirror.gcr.io:443` →
   `Negotiated TLS1.3 group: X25519MLKEM768` (same as `registry-1.docker.io`).

6. **The pinned action's inputs** — `gh api "repos/docker/setup-buildx-action/contents/action.yml?ref=8d2750c68a42422c14e847fe6c8ac0403b4cbd6f" --jq .content | base64 -d`
   (the SHA equals the `v3.12.0` tag: `gh api repos/docker/setup-buildx-action/git/refs/tags/v3.12.0 --jq .object.sha`
   → `8d2750c68a42422c14e847fe6c8ac0403b4cbd6f`, 40 chars). Inputs: `version driver driver-opts
   buildkitd-flags buildkitd-config buildkitd-config-inline use name endpoint platforms append keep-state
   cache-binary cleanup config config-inline install`; `config`/`config-inline` carry
   `deprecationMessage: 'Use buildkitd-config[-inline] instead'`; `driver` defaults to
   `docker-container`; `driver-opts` is documented as "List of additional driver-specific options. (eg.
   image=moby/buildkit:master)".

7. **The tag is ignored for content; blobs stay on the mirror host** (2026-12-16, local Docker 29.9.2):
   `docker buildx create --driver docker-container --driver-opt image=mirror.gcr.io/moby/buildkit:v0.0.0-nonexistent@sha256:806a47f6… --bootstrap`
   → `BuildKit version: v0.35.2`; `docker run --rm mirror.gcr.io/library/node:does-not-exist@sha256:83079001… true`
   → `Pulling from library/node … Digest: sha256:83079001…`, rc 0. A ranged blob GET with `curl -L -w '%{url_effective}'`
   ends on `https://mirror.gcr.io/artifacts-downloads/…` (same host, no third-party redirect host).

### Pin census (every consumer of the base-image string; repo-research sweep + own greps)

| # | File:anchor | Pattern today | On the mirror prefix | Plan |
|---|---|---|---|---|
| 1 | `apps/web-platform/Dockerfile` FROM `deps` / `egress-injector-verified` / `cli-tools` | `FROM node:24-trixie-slim@sha256:…` | — | Edit (the change) |
| 2 | `apps/web-platform/test/dockerfile-pqc-runtime-floor.test.ts` `TRIXIE_PIN_RE` + fixtures ~L200-240 | `^node:24-trixie-slim@sha256:[0-9a-f]{64}$` | RED | Tighten to REQUIRE the mirror prefix (Guard 2) |
| 3 | `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` `dockerfileBakeProblems` (`nodeFrom` regex) | `^FROM (node:24-trixie-slim@sha256:…) AS deps$` | RED (`FROM undefined …`) | REQUIRE the `mirror.gcr.io/library/` prefix (CTO A3); its `docker\.io` ban is satisfied by `mirror.gcr.io` |
| 4 | `apps/web-platform/scripts/lib/in-image-copy-src.test.sh` assertion 9 | `^FROM node:24-trixie-slim@sha256:` anchors | RED | Anchor on the mirror form; whole-string parity with helpers (CTO R5) |
| 5 | `plugins/soleur/skills/community/test/community-argv.test.sh` `PINNED_IMAGE`, `dockerfile_pins_image`, `tamper_digest`, `tamper_all_hex`, regex check in the not-exercised arm | bare form everywhere | RED, and the "digest moved on is RED" row turns VACUOUS-GREEN | Move all five to the mirror form in one edit; keep the exact assertion count |
| 6 | `apps/web-platform/test/c4-likec4-version-pin.test.ts` `NODE_DIGEST_FROM` + synthetic `DIGEST` fixture (`node:22-slim@sha256:aaa…`, ~L635, and the `cliFrom` override ~L1023) | `^node:[^@\s]+@sha256:[0-9a-f]{64}$` | RED | REQUIRE the prefix (`^mirror\.gcr\.io\/library\/node:[^@\s]+@sha256:[0-9a-f]{64}$`, CTO A3) and move the synthetic fixtures to the mirror form so they stay compliant |
| 7 | `apps/web-platform/test/infra/egress-injector-spike/lib/bringup.sh` `SPIKE_BASE_IMAGE` sed | `^FROM \(node:[^ ]*@sha256:…\) AS cli-tools$` | RED (harness_fail TUPLE_CHECK) | Parse the full mirror form only; keep the loud `harness_fail` when absent, never fall back to the bare form (CTO A3) |
| 8 | `apps/web-platform/scripts/sandbox-canary-verify-in-image.sh` `IMG=` default | bare form | not broken; still a Docker Hub pull (guards-advisory, same-repo PRs) | Move to mirror form (CTO R5) |
| 9 | `apps/web-platform/scripts/plugin-root-propagation-verify-in-image.sh` `IMG=` default | bare form | same | Move to mirror form (CTO R5) |
| — | `docker-run-tuple-posture.test.ts:156`, `sandbox-masked-proc-docker.test.sh:197`, generic `^FROM\s+\S+` parsers (`dockerfile-git-version-floor`, `dockerfile-runner-ssh-client`, `dockerfile-kb-semantic-weights`, `registry-embedding`, `cloud-init-user-data-size`, `git-data-flag-precheck.sh`) | tolerant (`\S+` / `[A-Za-z0-9._/-]+`) | GREEN | No edit; run them |

No test references `setup-buildx`, `driver`, or `driver-opts` today (repo-research Q3); the
`c4-likec4-version-pin.test.ts` job/step allowlists never match the setup-buildx step. No
Dependabot/Renovate config manages Docker images (`renovate.json5` was removed in #7283; rotation is
manual, #7288).

### Institutional learnings applied

- `2026-11-03-base-image-cve-bump-is-a-pin-census-not-a-digest-edit.md` — the digest is a census, not
  one edit; its "two FROM lines, five places" count is stale (three FROMs now). This plan's census table
  is the current one.
- `2026-10-08-a-pin-copied-into-three-suites-had-one-detector-and-two-silent-copies.md` — derive copies
  from one leader; parity checks stay whole-string.
- `2026-10-28-an-ecr-dead-latch-made-the-cold-run-converge-instead-of-timing-out-empty.md` and
  `.github/scripts/supabase-pre-pull-images.sh` header — `public.ecr.aws` throttles shared runner IPs
  (`toomanyrequests`, `Data limit exceeded`): evidence against ECR as the mirror.
- `2026-12-01-i-pinned-the-template-source-and-each-round-found-a-new-escape-until-i-pinned-the-parsed-render.md`
  and `security-issues/ghcr-login-github-token-reachable-by-fork-code-20261027.md` — a workflow guard
  must not be escapable by a spelling it does not parse. Guard 1 answers this by deny-by-default (see
  its Property) rather than by parsing.
- `2026-07-27-a-check-that-cannot-report-is-indistinguishable-from-one-that-passed.md`,
  `2026-09-20-every-defect-in-my-fix-was-a-sentence-i-could-have-run.md` — every guard gets a dispatch
  floor and the population is counted by the same derivation the guard uses.
- `build-errors/2026-07-02-dockerfile-copy-of-dockerignored-path-breaks-release-build.md` — PR CI does
  not run the release build; the release's own first post-merge run is the P3 verification.

### Related issues / PRs

- #7288 (manual digest rotation) — gains the new BuildKit pin (comment, Phase 5).
- #13319 (C4: egress gateway squid pull) — unchanged.
- Open PRs touching the same files on unrelated topics (parent collision gate): #14274, #13557, #12395, #7390.

### CLAUDE.md / repo conventions

Every image is digest-pinned; actions are SHA-pinned (`docker/setup-buildx-action@8d2750c… # v3.12.0`
stays as is). `web-platform-build` is secret-free by construction. Suites under
`plugins/soleur/test/*.test.sh` auto-register through `scripts/test-all.sh` `SUITE_GLOBS`.

### Stack Skills

- soleur:typescript-node (the repo has `tsconfig.json`; the `.test.ts` regex edits follow it)

### Functional overlap

`soleur:engineering:discovery:functional-discovery`: no community skill or agent overlaps (3 of 3
registries queried; nothing installed).

## Proposed Solution

### Phase 1 — Buildx steps pull BuildKit from the mirror (four workflows)

In each of `.github/workflows/ci.yml` (job `web-platform-build`, step "Set up Docker Buildx"),
`.github/workflows/reusable-release.yml` ("Set up Docker Buildx"; keep its `if:`, and extend its
v0116-1 comment by one line: the BuildKit release is pinned, not floated), `.github/workflows/build-inngest-config-bundle.yml` ("Set up Buildx") and
`.github/workflows/egress-chain-measure.yml` ("Set up Buildx"), add:

```yaml
        with:
          # BuildKit from mirror.gcr.io, not anonymous Docker Hub (#14288). The digest decides the
          # image (the tag is informational); same digest as moby/buildkit:v0.35.2 on Docker Hub,
          # identical in every setup-buildx step.
          # To rotate: knowledge-base/engineering/operations/runbooks/build-image-pin-rotation.md
          driver-opts: image=mirror.gcr.io/moby/buildkit:v0.35.2@sha256:806a47f64ca083ba5729962932a9a5221cce2caf09948e20e671161835091f0c
```

Code comments point at the runbook path, never at an ADR ordinal or an issue number (both can
change or close). No `driver:` key (default stays `docker-container`, preserving the v0116-1 layer-production invariant
on the release). No change to any `docker/build-push-action` step (the `c4-likec4-version-pin`
`with:` allowlist on the cli-tools step stays satisfied). Re-verify at work time that
`mirror.gcr.io/moby/buildkit:v0.35.2` still resolves to `sha256:806a47f6…` before committing.

### Phase 2 — Dockerfile base image from the mirror

`apps/web-platform/Dockerfile` lines 3, 68, 79: replace `FROM node:24-trixie-slim@sha256:830790…`
with `FROM mirror.gcr.io/library/node:24-trixie-slim@sha256:830790…` (same digest, same `AS` alias).
Keep the line-2 comment's Node/OpenSSL facts and replace only its tail with: `Pulled from mirror.gcr.io,
never bare Docker Hub; the digest decides the image, the tag is informational. To rotate (6 follower sites, all test-checked):
knowledge-base/engineering/operations/runbooks/build-image-pin-rotation.md`. The comment must NOT contain
the substring `docker.io`: `iron-proxy-image-pin.test.ts` bans it on every Dockerfile line, comments
included (say "Docker Hub"). No other Dockerfile line changes.

### Phase 3 — Pin census and parity tests (same commit as Phase 2)

Edit every census row 2–9. Every guard and every pin reader REQUIRES the `mirror.gcr.io/library/` form
(CTO A3) — no test accepts both forms, so a rotation that drops the prefix fails several suites at once. In `community-argv.test.sh`, keep the exact anti-vacuity assertion total unchanged
(the file prints an exact count) — every row is a pattern edit, none is added or removed; the
vacuous-green "digest moved on is RED" row becomes real again because `dockerfile_pins_image`,
`tamper_digest` and `tamper_all_hex` all move to the mirror anchor together. The exact total is
`1596` today (`community-argv.test.sh` `ANTI-VACUITY FLOOR … expected exactly 1596`) and stays `1596`:
the "doctored file still carries a mirror-anchored FROM" check is a `harness_fail` precondition inside
the existing tamper helper, not a new counted row.

Per-file detail the census table does not carry (typescript-reviewer):

- `dockerfile-pqc-runtime-floor.test.ts` — Guard 2 lives in the file's EXISTING
  `describe("Guard 1: … base-image … pin census")` block (~L177–239), not in its "Guard 2: … PQC floor"
  block. Move to the mirror form: the `ok` fixture (~L203), the scratch cases (~L206–208), the
  digest-divergence pair (~L218–219), the rotation pair (~L232–233) and the `toEqual` expectation (~L237,
  `` `mirror.gcr.io/library/node:24-trixie-slim@sha256:${rotated}` ``). Move the tag-rejection fixtures
  (~L189 `node:24-slim`, ~L190 `node:22-slim`, ~L193 lowercase `from node:22-slim … as deps`) to the
  mirror prefix so each is still rejected for its TAG, not for the missing prefix; keep ~L191
  (`docker.io/…24-bookworm-slim`). The divergence case (~L216–222) also asserts
  `reason` matches `/digest divergence/`. Update the reason strings (~L70, ~L112) and the ~L178 title to
  name `mirror.gcr.io/library/node:24-trixie-slim`. At work time confirm the `externalStages` filter
  (~L182, built on `TRIXIE_PIN_RE`) cannot make that `it()` vacuous on a full revert — the
  `checkBaseImageCensus` assertion must fail first.
- `iron-proxy-image-pin.test.ts` — the `nodeFrom` regex is
  `^FROM (mirror\.gcr\.io\/library\/node:24-trixie-slim@sha256:[0-9a-f]{64}) AS deps$`; add an `it.each`
  row `['the deps base reverts to Docker Hub', (t) => t.replace(/^FROM mirror\.gcr\.io\/library\/(node:\S+) AS deps$/m, 'FROM $1 AS deps')]`
  and push `"deps is not FROM the mirror-pinned node base"` when `nodeFrom` is undefined.
- `c4-likec4-version-pin.test.ts` — move `DIGEST` (~L635) and the `cliFrom` override (~L1023) to the
  mirror form; add an "all stages bare" case
  (`dockerfile().split(DIGEST).join(BARE)` → `/\`cli-tools\` must be FROM the pinned node base digest/`).
- Every failure message in rows 2–9 follows the Guard Contract's failure-message contract.

### Phase 4 — Regression guards (write each guard's mutation matrix first — see Guard Contract)

- Guard 1: the checker `plugins/soleur/test/lib/check-buildx-pins.sh` plus the unit suite
  `plugins/soleur/test/ci-buildx-mirror-pin.test.sh` and the live suite
  `plugins/soleur/test/ci-buildx-mirror-pin-live.test.sh` (both picked up by `scripts/test-all.sh`
  `SUITE_GLOBS`). In `scripts/lib/test-affected-paths.sh`, add the LIVE label to `ALWAYS_ON_SUITES` and
  give the unit label an `AFFECTED_*_PATHS` declaration on the `.github/workflows/` and
  `.github/actions/` prefixes plus its own files (CTO T1); run `bash scripts/lint-orphan-test-suites.sh`
  once the files are tracked.
- Guard 2: `TRIXIE_PIN_RE` in `dockerfile-pqc-runtime-floor.test.ts` requires the mirror prefix, written
  as the regex literal `/^mirror\.gcr\.io\/library\/node:24-trixie-slim@sha256:[0-9a-f]{64}$/` (escaped dots).

### Phase 4b — Pre-merge cache A/B (REQUIRED, CTO A2), via a committed script

Create `apps/web-platform/scripts/buildkit-cache-ab.sh` and `apps/web-platform/scripts/buildkit-cache-ab.test.sh`
(stubs `docker`/`gh` on `PATH`; asserts the cleanup trap, the isolated `DOCKER_CONFIG` and every exit
code). The script varies ONE axis per run: `--dockerfile-control <git-ref>` (this PR: `origin/main` vs
the working tree, same BuildKit pin) or `--buildkit-control <img> --buildkit-treatment <img>` (future
BuildKit bumps, same Dockerfile — CTO A4). It never runs on node digest rotations.

- **Refuses CI.** Exit 3 when `CI` or `GITHUB_ACTIONS` is set (its test runs in CI test legs via
  `SUITE_GLOBS` and must never reach a real `gh`/`docker`). Never `set -x`.
- **Scratch.** `--scratch <parent>` names a PARENT directory (default `$HOME/.cache`, never tmpfs); the
  script always creates `SCRATCH="$(mktemp -d "<parent>/buildkit-cache-ab.XXXXXX")"` under `umask 077`,
  prints its path at start, and only ever deletes that path
  (`[[ -n "${SCRATCH:-}" && "$SCRATCH" == */buildkit-cache-ab.* ]] && rm -rf -- "$SCRATCH"`). Every
  resource variable starts empty before the trap is installed; cleanup skips empty ones.
- **Isolation, no `docker login`, no token at rest** (security-sentinel P1-1: `docker login` into an
  empty config can write the token into the OS keyring through the default credential store, which
  outlives the temp dir). Before switching, capture `DOCKER_HOST` from
  `docker context inspect --format '{{.Endpoints.docker.Host}}'` and export it, and record
  `docker buildx version`. Then `DOCKER_CONFIG="$SCRATCH/docker-config"` with `config.json` =
  `{"credHelpers":{"ghcr.io":"soleurab"}}` and a helper `$SCRATCH/bin/docker-credential-soleurab`
  prepended to `PATH`: on `get` it refuses any server other than `ghcr.io` (exit 1) and prints
  `{"ServerURL":"ghcr.io","Username":"x","Secret":"<gh auth token>"}`; `store`/`erase` exit 0 and write
  nothing. Assert `jq -e '(.credsStore // "") == "" and (.auths // {}) == {}'` on that config and that
  `docker buildx version` is unchanged (exit 3 otherwise). Precondition: `gh api -i /user` →
  `X-OAuth-Scopes` contains `read:packages` (exit 3; print the scopes, never the token). Never `--push`,
  never `--cache-to`.
- **Preflight (exit 3, nothing created outside `$SCRATCH`).** Free space on `$SCRATCH` and on the docker
  root (`docker info --format '{{.DockerRootDir}}'`) is at least 3x the summed layer size of
  `ghcr.io/jikig-ai/soleur-web-platform:latest` (`docker buildx imagetools inspect --raw`); print both
  numbers. Resolve `:latest` to its digest ONCE here; both arms use
  `--cache-from type=registry,ref=ghcr.io/jikig-ai/soleur-web-platform@sha256:<resolved>` (if BuildKit
  refuses a digest ref for a cache import, keep `:latest`, re-resolve after the treatment arm and exit 2
  when it moved).
- **Contexts.** Validate each ref with `git rev-parse --verify --end-of-options "<ref>^{commit}"` and
  materialise BOTH arms with `git archive <commit> apps/web-platform | tar -x -C "$SCRATCH/<arm>-ctx"`
  (treatment = `HEAD`, so the change is committed first; untracked files never enter a context).
- **Builder.** A uniquely named `docker-container` builder per arm with
  `--driver-opt image=<the arm's BuildKit pin>`, pruned/recreated between arms.
- **Build, per arm.** `timeout --foreground --kill-after=30s 45m docker buildx build --builder <b>
  --progress plain --target cli-tools --cache-from <as above>
  --output type=oci,dest=$SCRATCH/<arm>,tar=false $SCRATCH/<arm>-ctx/apps/web-platform` (no
  build-contexts, no secrets, no `--no-cache`); the log is teed to `$SCRATCH/<arm>.log`.
- **Compare.** Per arm, the set of CACHED step descriptions:
  `awk '/^#[0-9]+ \[/{d[$1]=$0} /^#[0-9]+ CACHED/{print d[$1]}' <arm>.log | grep -vE '\] FROM |\[internal\]' | sed -E 's/^#[0-9]+ //' | sort -u`
  (step ids are not joinable across logs, and the FROM / `[internal] load metadata` lines differ by
  construction, so they are excluded); and the layer digests of each OCI layout
  (`index.json` → manifest blob → `.layers[].digest`).
- **Exit codes.** 0 PASS: identical CACHED sets, which include every `RUN npm install -g` step of
  `cli-tools`, and identical layer digests. 1 FAIL. 2 INCONCLUSIVE: the control arm's log shows
  `importing cache manifest from ghcr.io/jikig-ai/soleur-web-platform` without a `401`/`403`/`failed to`
  on that import, and still missed the cache (stale `:latest`, other BuildKit) — or a timeout. 3
  preflight/environment/ERROR, INCLUDING a cache-import auth or fetch error and a control-arm log with
  no `importing cache manifest from` line at all (so a broken `--cache-from` cannot masquerade as
  INCONCLUSIVE — CTO, 2026-12-16).
- **Cleanup.** `trap cleanup EXIT; trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP`;
  `cleanup` runs once: `docker buildx rm -f <builders>` FIRST (buildx keeps builder metadata under
  `$DOCKER_CONFIG/buildx`), then `rm -rf` of the script-created `$SCRATCH` (which holds `DOCKER_CONFIG`).
- **Output.** Both arms' CACHED lists and layer digests in a fenced block for the PR body.

On exit 2 the script prints `INCONCLUSIVE: control arm missed ghcr :latest; the next release is cold
regardless of this change; AC12 decides` and nothing else — no seeded-registry fallback (CTO 4b-F,
amending A2). An INCONCLUSIVE result is recorded in the PR body, and because the next release is then
cold, AC12 also watches that release's deploy pull and duration (the v0116-1 timeout risk).

**`buildkit-cache-ab.test.sh` minimum cases** (strict-argv `docker`/`gh` stubs on `PATH`: any argv not
modeled exits 64 into a refusal log the suite asserts empty; `GH_TOKEN`/`GITHUB_TOKEN` unset; the
suite asserts `command -v gh`/`docker` resolve to the stubs before every case; the stub token is the
sentinel `ghs_SENTINEL_ab_14288`): (1) PASS → 0 with differing step ids and differing `[internal]`
lines; (2) FAIL → 1 twice (an `npm install -g` step not CACHED in treatment; equal CACHED sets but one
layer digest differs); (3) INCONCLUSIVE → 2 (control miss, exact message; stub rc 124); (4) exit 3 for
no `read:packages`, low disk, `buildx version` failing, `CI=true`, and a cache-import `401` — each with
zero `create` calls; (5) isolation: a sentinel Docker client config under the stub `$HOME` is byte-identical after
every case, no `login`/`logout`/`--push`/`--cache-to` in the argv log, and the token sentinel appears
nowhere in stdout, stderr, `<arm>.log` or `$SCRATCH` outside the helper's output; (6) INT and TERM to a
stubbed long build (synchronised on a FIFO the stub writes, never `sleep`): cleanup runs exactly once,
`buildx rm` before the directory removal, within 5 s; (7) argument validation (both axes, neither, a
control without a treatment); (8) selector mutants (drop `--driver-opt image=` or `--cache-from`) are
refused by the stubs and the suite goes RED. If the suite backgrounds the script, add its `floor` row to
`scripts/suite-durations.tsv`.

If the work environment has no docker or the script exits 3, record
`technical: unverified - no-tool: <reason>` and keep the PR in draft: AC11 is a hold, not a skip.

### Phase 5 — Architecture record and follow-through

- Runbook `knowledge-base/engineering/operations/runbooks/build-image-pin-rotation.md` (frontmatter
  `category: infrastructure`, `tags: [docker, digest, buildkit, rotation, runbook]`), the ONE home of
  the rotation procedure (CTO devex P1-1). **Node base digest:** (1) resolve the new TAG on
  `registry-1.docker.io` (the source of truth), then HEAD that digest on `mirror.gcr.io/library/node`
  and require the same `Docker-Content-Digest` (commands inline) — the mirror check is availability
  only, never take a digest from a mirror tag lookup; not on the mirror yet → wait, never fall back; (2) edit every follower by content
  anchor: the 3 `FROM mirror.gcr.io/library/node:` lines, the `IMG=` default of both
  `*-verify-in-image.sh` helpers, `PINNED_IMAGE=` in `community-argv.test.sh`; (3) run the census suites
  (named); (4) no cache A/B (a node rotation invalidates the base layer by design); (5) confirm tag/digest agreement —
  `docker buildx imagetools inspect mirror.gcr.io/library/node:24-trixie-slim` reports the new digest —
  and paste the output; (6) the PR body lists the six follower sites with before/after digests. **BuildKit pin:** (1) the same
  Docker-Hub-resolves, mirror-confirms check for `moby/buildkit:vX.Y.Z`; (2) edit the `driver-opts: image=` line of every setup-buildx step (Guard 1
  requires them identical — use Guard 1 as the check, not a literal-digest grep); (3) confirm
  `docker buildx imagetools inspect mirror.gcr.io/moby/buildkit:vX.Y.Z` reports the pinned digest and
  paste the output; (4) run `buildkit-cache-ab.sh --buildkit-control <old> --buildkit-treatment <new>`
  and paste its output.
- ADR-351 (provisional: ADR-350 is already used on the pushed branch
  `feat-wave-3b-ops-security-github-app`; re-probe every remote ref immediately before merge with
  `for r in $(git for-each-ref --format='%(refname)' refs/remotes/origin); do git ls-tree --name-only $r knowledge-base/engineering/architecture/decisions/; done | grep -oE 'ADR-3[5-9][0-9]' | sort -u`;
  a renumber sweeps `git grep -n 'ADR-351' -- knowledge-base/engineering knowledge-base/project/plans knowledge-base/project/specs`)
  via `soleur:architecture`. Code comments never cite the ordinal.
- C4 edit (`model.c4`, `views.c4`; `model.likec4.json` regenerates via the pre-commit hook).
- Comment on #7288: the BuildKit pin joins the rotation set; link the runbook (do not restate steps);
  note that the release previously floated `buildx-stable-1` (so BuildKit could change silently) and
  that a BuildKit bump needs `buildkit-cache-ab.sh` because the Dockerfile has no `# syntax=` line
  (CTO A4).
- `apps/web-platform/README.md` (the line that names the base image): one sentence that local Docker
  builds pull the base image from `mirror.gcr.io`, with the escape for networks that block it. Test the
  `--build-context <FROM ref>=docker-image://docker.io/library/node@sha256:<digest>` override at work time
  first; if BuildKit does not match a digest-qualified FROM that way, write "use a network that reaches
  mirror.gcr.io" instead. No `ARG BASE_IMAGE` escape hatch (it would reopen the second form CTO A3 forbids).
- File ONE deferral tracker for the remaining Docker Hub pulls off the required path (CTO R7, list below).

## Alternative Approaches Considered

| Approach | Verdict | Why |
|---|---|---|
| `public.ecr.aws/docker/library/node` | Rejected (CTO R1) | Same digest, but in-repo evidence of ECR throttling shared runner IPs; ECR has no official `moby/buildkit`, so two registries would be needed. |
| Self-maintained `ghcr.io/jikig-ai/*` mirror | Rejected (CTO R1) | New mirror workflow + public package for fork PRs + one more rotation site, to fix what a free mirror fixes. Next step only if `mirror.gcr.io` ever throttles runner IPs. |
| buildkitd `[registry."docker.io"] mirrors = ["mirror.gcr.io"]` instead of rewriting FROM (advisor) | Rejected (CTO A1) | A silent docker.io fallback makes the fix unobservable (logs still say docker.io), the cq-silent-fallback-must-mirror-to-sentry class; misses local builds and the helper `docker run`s. |
| `driver: docker` for `web-platform-build` (the issue's proposal) | Rejected (CTO R3) | Removes one pull but drifts from the release's builder (dockerd-embedded BuildKit vs pinned v0.35.2), and the leg depends on `mirror.gcr.io` for the node base anyway. Surfaced as an `operator (scope)` row. |
| Floating `mirror.gcr.io/moby/buildkit:buildx-stable-1` | Rejected (CTO R2) | A new BuildKit could change layer production under the release without a reviewed diff. |
| Docker Hub PAT via `docker/login-action` | Rejected (issue) | Breaks the secret-free fork-PR contract of `web-platform-build`. |
| `docker.io` fallback when the mirror fails | Rejected (CTO R9, amended by A1) | Reintroduces the throttle, and a fallback cannot be observed or tested (integrity is the digest's job, not the registry's). |

### Deferred (tracked, not in this PR — CTO R7)

One tracker issue lists the remaining Docker Hub pulls off the merge-queue path:
`apply-web-platform-infra.yml` `httpd:2.4-alpine` (production apply), `build-inngest-bootstrap-image.yml`
`FROM alpine:3.20` (dispatch), `fetch-iron-proxy-binary.sh` test mode `docker.io/ironsh/iron-proxy`
(run by egress-chain-measure on PRs), `egress-gateway-bootstrap.sh` `ubuntu/squid` (host IP, not a
shared runner), `rule-audit.yml` registry-1.docker.io manifest checks, the `vector-*.test.sh`
`timberio/vector` and `apt-bounded.test.sh` `bash:3.2` images, the stale
`scripts/encryption-posture-ledger.json` `Docker Hub` note ("Base container image registry"), and a
pin-freshness poll for the BuildKit pin (the `rule-audit.yml` pin-drift pattern; #7288 records that
nothing moves these digests).
Re-evaluation: any of these throttles in CI, or a second mirror decision. Milestone: per
`knowledge-base/product/roadmap.md` at filing. `iron-proxy-image-mirror.yml` (the one drawn Docker Hub
edge) is acknowledged, not deferred: it exists by design (ADR-325).

## Technical Considerations

- **v0116-1 invariant (P3).** The release keeps `docker-container` and the same BuildKit release; the base
  image bytes are identical; BuildKit's cache key is registry-independent (measurement 4). Expected first
  post-merge release: heavy layers `CACHED`, no multi-GB host re-pull.
- **egress-chain-measure on this PR.** Its `injector-key` hashes the Dockerfile range that contains line
  68, so this PR's run fetches the injector cold, and in test mode that fetch still reads
  `docker.io/ironsh/iron-proxy` (deferred row). A Docker Hub throttle there is the known residual, not a
  regression of this change.
- **sandbox-canary capture gate.** Its trigger set includes `apps/web-platform/Dockerfile` and
  `sandbox-canary-verify-in-image.sh`, so the advisory (non-required) gate runs on this PR; same digest
  means the fixture must not drift.
- **What this PR runs and what its merge does.** On the PR, `iron-proxy-image-mirror.yml`'s `rehearse`
  job runs (path `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts`) and `infra-validation.yml`
  runs (path `apps/web-platform/test/infra/**`). The merge triggers `web-platform-release.yml` (path
  `apps/web-platform/**`), which builds and deploys a new image — AC12 verifies that run.
  AC6 proves the change on `web-platform-build`'s runner image; only AC12 covers the release runner.
- **Guard 2 residual.** External images can also enter a Dockerfile via `COPY --from=<image-ref>`,
  `RUN --mount=…,from=<image-ref>` or a `# syntax=` frontend line. None exists today (every
  `COPY --from=` names a stage alias: `egress-injector`, `egress-injector-verified`, `builder`; no
  `# syntax=` line); Guard 2 does not cover them and the property is narrowed to `FROM` lines. Likewise a
  `build-contexts` / `--build-context` entry keyed on the node base ref would replace the image without a
  digest check; today the only one is the release's `egress-injector=…`. The README escape line therefore
  uses exactly `docker-image://docker.io/library/node@sha256:<the same digest>`, never a tag, a dir or an
  `oci-layout`.
- **No new secret, no new permission, no new workflow, no new job.**
- **NFR impact:** availability of CI and release builds (positive); supply-chain integrity unchanged
  (digest pins are the integrity anchor; the mirror is transport only).

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly — a broken builder or base reference
  fails the CI build or the release build before any image ships, so production keeps serving the
  previous image while merges stall on a red `test` aggregator.
- **If this leaks, the user's data is exposed via:** no path — the change pulls public images by digest
  with no credential; no user data, secret or token reaches `mirror.gcr.io`.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** the digest pins guarantee identical image bytes, so the only
  failure shape is a build that does not happen, which never reaches a user.
- `threshold: none, reason: the diff touches the Dockerfile and release workflow only to change the registry hostname of digest-pinned public images, so image content and runtime behaviour are unchanged.`

## Observability

```yaml
liveness_signal:
  what: "GitHub Actions conclusion of the required web-platform-build leg (rolled up by the required test aggregator) and of the release's Build and push Docker image step"
  cadence: "per pull_request, merge_group and release run"
  alert_target: "required test check on the PR / merge queue; the release failure email and SOLEUR_GHCR_PUSH_FAILED marker step"
  configured_in: ".github/workflows/ci.yml (web-platform-build, test aggregator); .github/workflows/reusable-release.yml (push_failed_marker)"

error_reporting:
  destination: "GitHub Actions step log + the test aggregator's per-leg diagnosis line"
  fail_loud: "the aggregator prints `web-platform-build: FAILED`; a mirror outage surfaces as a failed `Set up Docker Buildx` or `[internal] load metadata for mirror.gcr.io/...` line"

failure_modes:
  - mode: "mirror.gcr.io unreachable or throttling the runner IP"
    detection: "Set up Docker Buildx / build step fails; required test aggregator red"
    alert_route: "PR author / merge queue (required check); release failure email for the release path"
  - mode: "a future rotation reintroduces the bare docker.io form"
    detection: "Guard 1 (ci-buildx-mirror-pin.test.sh) or Guard 2 (dockerfile-pqc-runtime-floor.test.ts) RED in the required test aggregator"
    alert_route: "required test check on the rotating PR"
  - mode: "release inline cache stops hitting after the hostname change"
    detection: "first post-merge release log shows the heavy cli-tools/runner layers rebuilt instead of CACHED; deploy step duration jumps"
    alert_route: "soleur:postmerge reads the release run log and deploy timing (no SSH)"

logs:
  where: "GitHub Actions run logs"
  retention: "GitHub default for this repo (90 days)"

discoverability_test:
  # The smallest unauthenticated read of the liveness signal (the repo is public); runs in < 2 s.
  # Guard 1 itself (bash plugins/soleur/test/ci-buildx-mirror-pin.test.sh, prints "Failed: 0") is the
  # test of the property, not the discovery probe (deepen-plan 4.7 15-second cap).
  command: curl -fsS "https://api.github.com/repos/jikig-ai/soleur/actions/workflows/ci.yml/runs?branch=main&status=completed&per_page=1"
  expected_output: "success or failure"
```

## Encryption Posture

```yaml
at_rest: []   # no persistent store is introduced or changed
in_transit:
  - connection: "GitHub-hosted runner (dockerd and the docker-container BuildKit) -> mirror.gcr.io:443"
    enforced_at: "BuildKit and dockerd registry resolver defaults; Guard 1 rejects any driver / append / endpoint / buildkitd-config / buildkitd-config-inline / buildkitd-flags / config / config-inline key in a file that sets up buildx, and any driver-opts other than the single image= pin, so no insecure-registry setting can be added to a setup-buildx step"
    tls: "TLS 1.3; the server supports X25519MLKEM768 (openssl s_client, Measurement 5); dockerd and BuildKit offer it by default when built with Go >= 1.24 — client-side negotiation not measured"
    cert_verification: on
    does_not_defend: "mirror unavailability; disclosure of the runner IP and pulled digests to Google; provenance (the digest pin gives INTEGRITY only: dockerd verifies the BuildKit image, BuildKit verifies the node index, manifest, config and layers; no signature is verified); base-image freshness (#7288); runner-level configuration outside .github/ (e.g. /etc/docker/daemon.json)"
    disclosed_as: not-publicly-claimed
  - connection: "operator workstation (buildkit-cache-ab.sh, BuildKit) -> ghcr.io:443, read-only, the gh token supplied per request by a scoped credential helper"
    enforced_at: "BuildKit registry resolver defaults; the helper refuses any host other than ghcr.io; the script never runs docker login, so no token is written to disk or to an OS keyring"
    tls: "TLS 1.3 (GitHub Container Registry default)"
    cert_verification: on
    does_not_defend: "a compromised operator workstation (the token is readable by the operator's own processes while the script runs); a SIGKILL leaves $SCRATCH (no token in it) behind"
    disclosed_as: not-publicly-claimed
```

## Architecture Decision (ADR/C4)

### ADR

Create **ADR-351** (provisional; see Phase 5 for the all-refs probe and the renumber sweep) via
`soleur:architecture`: "CI and release builds pull Docker Official Images and BuildKit from
`mirror.gcr.io`, digest-pinned; never anonymous `docker.io`." Records: the decision (both pulls,
same digests), the BuildKit pin and why it is pinned (v0116-1), the rotation rule (HEAD the digest
on the mirror first; no fallback — one sentence linking the runbook, not a checklist), rejected
alternatives (as a link to this plan's table: ECR, GHCR self-mirror, buildkitd docker.io mirror config,
`driver: docker`, floating tag, PAT, fallback), the enforcing guards, a consequence line that
`mirror.gcr.io` answers the registry `tags/list` API (measured 200), so the mirror does not block future
Dependabot/Renovate automation (#7288), and `AP-012 (New vendor checklist): N/A — no
account, no credential, no env var, no Soleur-paid vendor; a free anonymous mirror of content-addressed
images`. Target ~30 lines. Status `accepted` at merge (no soak gate).

### C4 views

All three model files (`model.c4`, `views.c4`, `spec.c4`) were checked:

- External human actors: none new.
- External systems: `mirror.gcr.io` is new and not modeled → add `gcrMirror = system "mirror.gcr.io (Google Docker Hub mirror, public)" { #external … }`
  next to `dockerHub`; `github` (GitHub Actions) already exists; `dockerHub` stays as is (its
  description only covers the iron-proxy edge, which is unchanged).
- Edge: `github -> gcrMirror "CI and release image builds read the node base image index and the BuildKit image by digest, anonymously (#14288, ADR-351)" { technology "OCI distribution API over HTTPS (digest-pinned, anonymous)" }`.
- Views: add `gcrMirror` to the include lists in `views.c4` where `dockerHub` is included (lines ~51 and ~90).
- Containers / data stores / access relationships: none change.
- Validate with `apps/web-platform/test/c4-code-syntax.test.ts`, `apps/web-platform/test/c4-render.test.ts`,
  `plugins/soleur/test/c4-count-parity.test.sh` and `plugins/soleur/test/c4-model-freshness.test.sh`.

### Sequencing

None — the decision is true at merge.

## Guard Contract

### Guard 1 — setup-buildx steps bootstrap BuildKit only from the pinned mirror

Shape ruled by CTO G1, T1 and T2 (2026-12-16): line-based bash, deny-by-default, no YAML parser;
step-scoped with an indentation-aware step boundary; a synthetic-fixture unit suite plus a live suite.

**Property.** Over every tracked `*.yml` / `*.yaml` under `.github/workflows/` and `.github/actions/`
(recursive; a line whose first non-space character is `#` is excluded everywhere; trailing `\` lines are
joined before clause 5):

1. **Step-scoped.** A setup-buildx step is found from a line matching
   `uses:\s*['"]?[^'"#[:space:]]*setup-buildx-action@` (case-insensitive). Its boundary comes from
   indentation, never from every dash-space (`-\s`) line (a dash-space line inside a `run: |` block is not a step): it starts at
   the nearest line above matching `^(\s*)-\s` with less indentation than the `uses:` line, and ends
   before the next line whose indentation is at or below that dash. Each such step contains exactly one
   line matching
   `^\s*driver-opts:\s*image=mirror\.gcr\.io/moby/buildkit:v[0-9]+\.[0-9]+\.[0-9]+@sha256:[0-9a-f]{64}\s*$`
   (case-sensitive), and every `driver-opts:` line in the scanned files sits inside a setup-buildx step
   found the same way;
2. every `driver-opts:` line has exactly that single-line form (a block scalar, a list, or any extra
   option such as `network=host` is a violation);
3. the set of full `image=` values (trailing whitespace stripped) has exactly one member, and the step
   total is `>= 1`;
4. a file that contains a setup-buildx step contains no line
   `^\s*(driver|append|endpoint|buildkitd-config|buildkitd-config-inline|buildkitd-flags|config|config-inline):`
   — `config`/`config-inline` are the action's deprecated aliases of `buildkitd-config`/`-inline`
   (Measurement 6) (measured 0 today; accepted cost: an unrelated future key of those names in the same
   file fails loudly, naming file, line and key);
5. no tracked file outside `knowledge-base/` and this guard's own files matches
   `buildx[[:space:]]+create` (measured empty with `git grep -nE 'buildx[[:space:]]+create' -- ':!knowledge-base'`),
   so a hand-rolled builder cannot bypass the step check (residual: a command assembled from variables);
6. no non-comment line under `.github/` outside `.github/scripts/test/fixtures-*` matches
   `buildkitd\.default\.toml|BUILDX_CONFIG|insecure-registries|registry-mirrors` (measured: today's only
   hits are two lines in `.github/scripts/test/fixtures-validate-infra-templates.sh`), so no workflow can
   relax registry TLS for BuildKit outside the step inputs (security-sentinel P1-3).

The tag inside the pin is informational: Measurement 7 shows the digest alone decides the image, and
nothing offline can check that `v0.35.2` belongs to `sha256:806a47…`. The runbook therefore confirms
tag/digest agreement at rotation time (`docker buildx imagetools inspect mirror.gcr.io/moby/buildkit:vX.Y.Z`
and `… mirror.gcr.io/library/node:24-trixie-slim` must report the pinned digest; output goes in the
rotation PR body), and the comments beside each pin say the tag is informational (CTO, 2026-12-16).

**Assembly.** One checker function `check_buildx_pins <root> <file>...` in
`plugins/soleur/test/lib/check-buildx-pins.sh` (paths reported relative to `<root>`), sourced by two
registrations:

- **Unit suite** `plugins/soleur/test/ci-buildx-mirror-pin.test.sh` — runs the checker over heredoc-built
  synthetic mini-trees generated from one compliant step template with a synthetic digest
  (`sha256:` + 64 × `a`) and tag `v0.0.0`, so the suite is not a rotation follower and no row breaks on
  an unrelated workflow edit; plus ONE integration row over copies of only the four real files that
  carry a setup-buildx step (delete one pin, assert the violation names that file). Selected by its
  prefix edges (`.github/workflows/`, `.github/actions/`) plus its own and the checker's files; it fails
  if any row did not run (`print_results <floor>`).
- **Live suite** `plugins/soleur/test/ci-buildx-mirror-pin-live.test.sh` — runs the checker over
  `git ls-files` plus clauses 5–6 via `git grep`; prints `<N> setup-buildx steps checked`; fails when it
  finds no setup-buildx step. It is the ONLY label added to `ALWAYS_ON_SUITES` (precedent:
  `scripts/lint-guard-contract` / `scripts/lint-guard-contract-live` in `scripts/test-all.sh`).

Today's live population: 4 steps (ci.yml, reusable-release.yml, build-inngest-config-bundle.yml,
egress-chain-measure.yml).

**Failure-message contract** (this guard, Guard 2, and census readers rows 2–9; from the CTO devex
plan-review): one line per violation —
`<path>:<line>: <what is wrong> (found: <value>). Expected: <canonical form with the current pinned value>. Fix: <one action>. Rotation: knowledge-base/engineering/operations/runbooks/build-image-pin-rotation.md`.
For "not identical", `Expected:` names `.github/workflows/reusable-release.yml`'s value; for Guard 2
and the census readers, `Fix:` says "restore the mirror.gcr.io/library/ prefix; do not loosen this test".

**Mutation matrix** (unit rows on synthetic trees unless marked):

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete `driver-opts` from one of two pinned files | RED |
| 2 | Image becomes `moby/buildkit:v0.0.0@sha256:<synthetic>` (implicit docker.io) | RED |
| 3 | Image becomes tag-only `mirror.gcr.io/moby/buildkit:buildx-stable-1` | RED |
| 4 | A second setup-buildx step without `driver-opts` in a file that already has a pinned one | RED |
| 5 | Dispatch: empty file list / no setup-buildx step (unit and live) | RED (floor) |
| 6 | One file gets a different well-formed digest | RED (2 distinct values) |
| 7 | `driver: docker` added to one step | RED |
| 8 | `uses: Docker/Setup-Buildx-Action@<sha>` (mixed case) without a pin | RED |
| 9 | `driver-opts: \|` block scalar with the pinned image plus `network=host` | RED |
| 10 | `buildkitd-config-inline:`; separately `config-inline:`, `config:`, `buildkitd-config:`, `buildkitd-flags:`, `endpoint:` (one row each) | RED (each) |
| 11 | `append:` with a second node | RED |
| 12 | An unpinned step in `.github/actions/a/b/action.yaml` (nested, `.yaml`); separately in `.github/workflows/x.yaml` | RED (each) |
| 13 | `docker buildx create --use` in `scripts/x.sh`; separately in `plugins/soleur/test/other.test.sh`; separately split across a trailing `\` | RED (each) |
| 14 | Pin removed from file A's buildx step and placed under a non-buildx step in file B (tree counts stay equal) | RED, names A |
| 15 | Same file: buildx step unpinned, pin placed under the NEXT step's `with:` | RED |
| 16 | Two pin lines in one step | RED |
| 17 | `uses: "docker/setup-buildx-action@<sha>"` (quoted) without a pin | RED |
| 18 | One step keeps the digest but changes the tag (`v0.0.1@sha256:<same>`) | RED (2 distinct values) |
| 19 | The pin line commented out (`# driver-opts: image=…`) | RED |
| 20 | `image=mirrorXgcrXio/moby/buildkit:v0.0.0@sha256:<64hex>` (kills an unescaped-dot regex) | RED |
| 21 | 65-hex digest; separately an uppercase-hex digest | RED (each) |
| 22 | A `run: \|` step writing `buildkitd.default.toml`; separately an `env:` entry `BUILDX_CONFIG: …` | RED (each) |
| 23 | Integration row: copies of the four real files with one pin deleted | RED, names that file |

**Harness rows:** (a) every RED row asserts the mutated file's path and the runbook path appear in the
violation text; (b) must-PASS: a commented-out `# uses: docker/setup-buildx-action@…` line; an
`install: false` input on a pinned step; the real `uses: …@<sha> # v3.12.0` trailing-comment shape; a
file with two pinned steps; a step listing `with:` before `uses:`; a dash-space (`-\s`) line inside a `run: |` block
between `uses:` and `driver-opts:` — each PASS; (c) `print_results <floor>` with floor = assertion count,
so neutered assertions (`Passed: 0`, `Failed: 0`) exit non-zero; (d) checker-mutant audit recorded in the
suite header: neutering each of clauses 1–6 in turn, and each wrong implementation (case-sensitive
`uses:`, per-tree counting, digest-only set key, `*.yml`-only glob, split on every dash-space (`-\s`) line), turns at
least one row RED, and the pristine checker exits 0 (instrument control), as
`plugins/soleur/test/reusable-release-push-failed-marker.test.sh` records its own.

**Anchor.** The stored value is the BuildKit digest, edited in the same diff as the steps, so the guard
proves consistency, not integrity. Integrity is anchored outside the commit by the registry: the
digest must resolve on `mirror.gcr.io` and on `registry-1.docker.io` to the same index (the PR body
records the measurement command and output).

### Guard 2 — every external Dockerfile FROM is the mirror-prefixed pinned node image

**Property.** Every external `FROM` in `apps/web-platform/Dockerfile` (every stage that is not a
previously declared alias and not the `scratch AS egress-injector` placeholder) is
`mirror.gcr.io/library/node:24-trixie-slim@sha256:<64hex>`, all with one digest, and `runner` descends
from it.

**Assembly.** `parseAllFromDirectives` (comment-stripped, continuation-joined, `--platform`-style flags
skipped) feeding `checkBaseImageCensus` in `apps/web-platform/test/dockerfile-pqc-runtime-floor.test.ts`
— the primary chokepoint. Every other pin reader (census rows 3–9) also requires the mirror form (CTO
A3), so a reverted stage fails each reader that parses it.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Revert the `deps` FROM to bare `node:24-trixie-slim@sha256:…` | RED |
| 2 | Use explicit `docker.io/library/node:24-trixie-slim@sha256:…` | RED |
| 3 | Revert only `cli-tools` (third external FROM, after compliant `deps` and `egress-injector-verified`), built from the real file by regex replace with `mutant !== dockerfile` asserted | RED |
| 4 | Dispatch: Dockerfile with no FROM | RED (existing anti-vacuity) |
| 5 | Tag-only `mirror.gcr.io/library/node:24-trixie-slim` | RED |
| 6 | `FROM mirrorXgcrXio/library/node:24-trixie-slim@sha256:<h> AS deps` (kills an unescaped-dot regex) | RED |
| 7 | `FROM mirror.gcr.io/node:24-trixie-slim@sha256:<h> AS deps` (no `library/`) | RED |

Rows 1, 2, 3, 5, 6 and 7 are one `it.each` over `[label, src]`; each asserts `ok === false` AND `reason`
matches `/is not a digest-pinned/`, so a fixture that fails for another reason (no `runner` stage) cannot
pass. A helper `IMG=` revert is covered by `in-image-copy-src.test.sh` assertion 9 (census row 4), not by
this guard. Reverting `TRIXIE_PIN_RE`, the iron-proxy `nodeFrom` regex and `NODE_DIGEST_FROM` to their
pre-change forms must turn, respectively, this `it.each`, the iron-proxy "deps base reverts to Docker
Hub" row and the c4 "all stages bare" case RED (recorded in the PR body).

**Harness rows:** the existing synthetic fixtures move to the mirror form as listed in Phase 3, so each
stays RED (or GREEN) for the reason it is named for.

**Anchor.** Same as Guard 1: the digest is anchored by the two-registry identity measurement in the PR
body, not by the test.

## Files to Edit

- `.github/workflows/ci.yml` — `web-platform-build` "Set up Docker Buildx": add `with.driver-opts`
- `.github/workflows/reusable-release.yml` — "Set up Docker Buildx": add `with.driver-opts`; extend the v0116-1 comment
- `.github/workflows/build-inngest-config-bundle.yml` — "Set up Buildx": add `with.driver-opts`
- `.github/workflows/egress-chain-measure.yml` — "Set up Buildx": add `with.driver-opts`
- `apps/web-platform/Dockerfile` — three FROM lines + line-2 comment
- `apps/web-platform/scripts/sandbox-canary-verify-in-image.sh` — `IMG=` default
- `apps/web-platform/scripts/plugin-root-propagation-verify-in-image.sh` — `IMG=` default
- `apps/web-platform/scripts/lib/in-image-copy-src.test.sh` — assertion 9 anchors
- `apps/web-platform/test/dockerfile-pqc-runtime-floor.test.ts` — `TRIXIE_PIN_RE`, fixtures, new RED fixtures (Guard 2)
- `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` — `nodeFrom` regex in `dockerfileBakeProblems`, new revert row
- `apps/web-platform/test/c4-likec4-version-pin.test.ts` — `NODE_DIGEST_FROM`, `DIGEST` and `cliFrom` fixtures, new all-bare case
- `apps/web-platform/test/infra/egress-injector-spike/lib/bringup.sh` — `SPIKE_BASE_IMAGE` sed
- `plugins/soleur/skills/community/test/community-argv.test.sh` — `PINNED_IMAGE`, `dockerfile_pins_image`, `tamper_digest`, `tamper_all_hex`, not-exercised regex
- `knowledge-base/engineering/architecture/diagrams/model.c4` — `gcrMirror` system + edge
- `knowledge-base/engineering/architecture/diagrams/views.c4` — include `gcrMirror`
- `scripts/lib/test-affected-paths.sh` — Guard 1 live label in `ALWAYS_ON_SUITES`; unit label edge-declared
- `apps/web-platform/README.md` — one line on the mirror source and the blocked-network escape

## Files to Create

- `plugins/soleur/test/ci-buildx-mirror-pin.test.sh`, `plugins/soleur/test/ci-buildx-mirror-pin-live.test.sh`
  and the shared checker `plugins/soleur/test/lib/check-buildx-pins.sh` — Guard 1
- `apps/web-platform/scripts/buildkit-cache-ab.sh` and `apps/web-platform/scripts/buildkit-cache-ab.test.sh` — Phase 4b
- `knowledge-base/engineering/operations/runbooks/build-image-pin-rotation.md` — the rotation runbook
- `knowledge-base/engineering/architecture/decisions/ADR-351-ci-pulls-docker-official-images-and-buildkit-from-mirror-gcr.md` — via `soleur:architecture` (provisional ordinal)

## Open Code-Review Overlap

None — the bodies of all 107 open `code-review` issues (`gh issue list --label code-review --state open
--json number,title,body --limit 200`, 2026-12-16) were searched with `jq … contains($path)` for every
path in Files to Edit / Files to Create; zero matches.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "`web-platform-build` in `.github/workflows/ci.yml` no longer pulls `moby/buildkit:buildx-stable-1` from `registry-1.docker.io` and remains secret-free on fork PRs." | Phase 1 (ci.yml `driver-opts`), Guard 1, AC6 | mapped — mechanism differs from the issue's proposed `driver: docker` (CTO R3; `operator (scope)` row) |
| 2 | "`reusable-release.yml` retains the `docker-container` driver (preserving layer compatibility per the `v0116-1` post-mortem) while pulling BuildKit from a non-Docker-Hub registry; `build-inngest-config-bundle.yml` does the same." | Phase 1, measurement 4, Guard 1 | mapped |
| 3 | "`apps/web-platform/Dockerfile` no longer pulls `node:24-trixie-slim` anonymously from `registry-1.docker.io` (keep digest pinning intact)." | Phase 2, Phase 3, Guard 2 | mapped |
| 4 | "Existing workflow/pin tests (`reusable-release-push-failed-marker.test.sh`, `c4-likec4-version-pin.test.ts`, `ci-draft-light.test.sh`) remain green." | Phase 3 (census row 6), Test Scenarios | mapped |
| 5 | "Do **not** solve this by injecting a Docker Hub PAT into `ci.yml`" | Cut List; no secret added | mapped |
| 6 | [brief] "Verify mirror choice … and that the digest is identical on the mirror … measure … do not assume." | Measurements 1–4 | mapped |
| 7 | [brief] "check for other Dockerfiles/workflows/tests that pin or assert these image strings" | Pin census table | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Workflow edits (4 files) | asks 1–2 | asked |
| `egress-chain-measure.yml` edit | — | inferred — justification: a fourth setup-buildx step with the same Docker Hub pull, triggered by this PR's own Dockerfile change (CTO R4) |
| Dockerfile + census/test edits | asks 3–4, 7 | asked |
| Helper `IMG=` moves | — | inferred — justification: whole-string parity in in-image-copy-src assertion 9 and community-argv would otherwise need loosening to digest-only, and the helpers make the same anonymous pull (CTO R5) |
| Guard 1 + Guard 2 | — | inferred — justification: the enforcement contract; a manual rotation (#7288) that pastes the docker.io form back must go red (CTO R6) |
| Phase 4b cache A/B script | — | inferred — justification: P3 (the FROM-hostname change must not cost the release its cache; a post-merge miss is the v0116-1 timeout), CTO A2; committed as a script because CTO A4 reuses it for every BuildKit bump |
| Rotation runbook + README line | — | inferred — justification: P5 and CTO devex P1-1 (one discoverable home for the six-site rotation procedure; code comments point to it) |
| ADR-351 + C4 edit | — | inferred — justification: repo process, not a user ask: plan Phase 2.10 makes the ADR/C4 a deliverable of a new external build-input source (CTO R8) |
| #7288 comment + deferral tracker | — | inferred — justification: the new BuildKit pin needs a rotation owner; off-path Docker Hub pulls need a tracker per the deferral rule (CTO R2, R7) |

### Split Assessment

- Subsystems touched: 4 — `.github`, `apps/web-platform`, `plugins/soleur`, `knowledge-base`
- Planned files: 24 | Estimated changed lines: ~700 (cache A/B script + test ~260, Guard 1 checker + two suites ~220, runbook ~70, ADR ~30, the rest one- to fifteen-line edits)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the subsystem count trips only because the parity tests live beside the
  files they pin; splitting the Dockerfile from its parity tests would land a red `test` aggregator, and
  the ADR/C4 must ship with the change (`soleur:plan` skill Phase 2.10).

## Acceptance Criteria

### Pre-merge (PR)

- [ ] AC1: Guard 1's live run prints `4 setup-buildx steps checked` and `Failed: 0`, and
      `git grep -hoE 'image=mirror\.gcr\.io/moby/buildkit:[^[:space:]]+' -- .github | sort | uniq -c`
      prints exactly one line:
      `4 image=mirror.gcr.io/moby/buildkit:v0.35.2@sha256:806a47f64ca083ba5729962932a9a5221cce2caf09948e20e671161835091f0c`.
- [ ] AC2: `grep -cE '^FROM mirror\.gcr\.io/library/node:24-trixie-slim@sha256:83079001d4ca6bf276035aa1c7b819b9542fc87a858a4fdc52ccc014bbf92143 AS ' apps/web-platform/Dockerfile`
      prints `3`, and `grep -ciE '^\s*FROM\s+(--\S+\s+)*((index\.|registry-1\.)?docker\.io/)?(library/)?node:' apps/web-platform/Dockerfile` prints `0`.
- [ ] AC3: `git grep -lE '83079001d4ca6bf276035aa1c7b819b9542fc87a858a4fdc52ccc014bbf92143' -- ':!knowledge-base'`
      lists exactly `apps/web-platform/Dockerfile`, the two `*-verify-in-image.sh` helpers and
      `community-argv.test.sh` (measured: these 4 today), and
      `git grep -nE '83079001d4ca6bf2' -- ':!knowledge-base' | grep -vcF 'mirror.gcr.io/library/node:24-trixie-slim@sha256:83079001'` prints `0`.
- [ ] AC4: both Guard 1 suites exit 0 printing `Failed: 0` through `print_results <floor>`; every
      mutation row's violation text names the fixture path and the runbook path; the suite header
      records the checker-mutant audit (each neutered clause and each wrong implementation turns >= 1
      row RED; the pristine checker exits 0).
- [ ] AC5: these pass — `dockerfile-pqc-runtime-floor.test.ts`, `infra/iron-proxy-image-pin.test.ts`,
      `c4-likec4-version-pin.test.ts` (vitest), `in-image-copy-src.test.sh`, `community-argv.test.sh`
      (still `expected exactly 1596`), `reusable-release-push-failed-marker.test.sh`,
      `scripts/ci-draft-light.test.sh`, `buildkit-cache-ab.test.sh` — AND reverting each of
      `TRIXIE_PIN_RE`, the iron-proxy `nodeFrom` regex and `NODE_DIGEST_FROM` to its pre-change form
      turns the corresponding new row RED (recorded in the PR body).
- [ ] AC6: `gh run view <run-id> --repo jikig-ai/soleur --log --job <web-platform-build job id>` for this
      PR's green `web-platform-build` contains `pulling image mirror.gcr.io/moby/buildkit:v0.35.2@sha256:806a47f6`
      and `load metadata for mirror.gcr.io/library/node:24-trixie-slim@sha256:83079001`, and contains
      neither `pulling image moby/buildkit` nor `load metadata for docker.io/`;
      `git diff origin/main...HEAD -- .github/workflows/ci.yml` shows only the added `with:` lines.
- [ ] AC7: ADR-351 (or its re-probed ordinal) exists with `## Decision`, `## Alternatives Considered`
      and the AP-012 line; C4 adds `gcrMirror` + the `github -> gcrMirror` edge and includes it in
      `views.c4`; `c4-code-syntax`, `c4-render`, `c4-count-parity` and `c4-model-freshness` pass.
- [ ] AC8: the runbook exists; `grep -c 'build-image-pin-rotation.md'` is >= 1 in the Dockerfile and in
      each of the four workflows (counts in the PR body); Guard 1 harness row (a) asserts at runtime that
      the runbook path appears in every violation line.
- [ ] AC9: The PR body records the two-registry digest-identity measurement (command + output) for both
      images, and `Closes #14288`.
- [ ] AC10: A comment on #7288 links the runbook and records the BuildKit pin; ONE deferral tracker
      issue lists the CTO R7 rows (plus the ledger note and the BuildKit pin-freshness poll) and is
      linked from the PR body.
- [ ] AC11: `buildkit-cache-ab.sh --dockerfile-control origin/main` exited 0 — or exited 2
      (INCONCLUSIVE) and the PR body says so — its output block is in the PR body, and
      the sha256 of the operator's Docker client config (or ABSENT) plus the
      `secret-tool search server ghcr.io` / `pass ls` listing (whichever exists) are identical before and
      after the run.

### Post-merge (release)

- [ ] AC12: The merge's `web-platform-release.yml` run
      (`gh run list --workflow web-platform-release.yml --branch main --limit 6 --json databaseId,headSha,conclusion`,
      selected by the merge SHA) is green; its log contains `pulling image mirror.gcr.io/moby/buildkit:v0.35.2`;
      `gh run view <id> --log | cut -f3- | sed -E 's/^[0-9T:.Z-]+ //' | awk '/^#[0-9]+ \[/{d[$1]=$0} /^#[0-9]+ CACHED/{print d[$1]}' | grep -c 'RUN npm install -g'`
      (GitHub prefixes every log line with job, step and timestamp, so a `^#` anchor never matches raw)
      is >= `awk '/AS cli-tools$/,/^FROM /' apps/web-platform/Dockerfile | grep -c 'RUN npm install -g'`; and the deploy job's duration
      (`gh run view <id> --json jobs --jq '.jobs[]|{name,startedAt,completedAt}'`) is <= the maximum of
      the previous five web-platform deploy durations; if AC11 was INCONCLUSIVE, the deploy step's
      image-pull log lines are read as well, and a duration above that maximum opens an incident
      check before the next merge — run by `soleur:postmerge`, no SSH.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO ruled R1–R9 and A1–A4 (decision-challenges.md). Risks: (medium) the release
inline-cache claim — proven pre-merge on the real `ghcr :latest` cache by `buildkit-cache-ab.sh` (AC11)
and again post-merge (AC12);
(medium) five-plus test anchors pin the bare form and must move in the same commit or the `test`
aggregator goes red; (low) egress-chain-measure fetches its injector cold on this PR and still touches
Docker Hub in test mode; (low) `mirror.gcr.io` replaces `docker.io` as the single registry dependency
of the build, with no published SLA; (low) a second manual pin (BuildKit) joins #7288. No secrets, no
user data, no runtime code; blast radius is CI and the release build; image content is unchanged.

Product/UX Gate: not applicable — no UI surface (no file matches the UI-surface term list).

## Test Scenarios

- Given the four edited workflows, when the Guard 1 live suite runs, then it reports 4 setup-buildx steps checked and `Failed: 0` (unit, live tree).
- Given each Guard 1 synthetic mutation tree, when the checker runs on it, then it reports a violation naming the mutated file and the runbook path; given each must-PASS tree, it passes (unit).
- Given the edited Dockerfile, when `dockerfile-pqc-runtime-floor.test.ts` runs, then the census is `ok` with one digest; given each Guard 2 matrix fixture, then it is rejected with `/is not a digest-pinned/` (unit).
- Given stubbed `docker`/`gh` on `PATH`, when `buildkit-cache-ab.sh` runs to PASS, FAIL, INCONCLUSIVE and preflight failure, then it exits 0/1/2/3, removes its builders and scratch dir, and never writes the real `DOCKER_CONFIG` (unit).
- Given the edited Dockerfile and helpers, when `in-image-copy-src.test.sh` assertion 9 runs, then all three pin sites agree on the whole mirror string; given a helper on the bare form, then it fails (unit).
- Given `community-argv.test.sh`, when run without `COMMUNITY_ARGV_DOCKER`, then the pinned-image rows pass and the "digest moved on is RED" row fails its doctored Dockerfile for a real digest mismatch (a `harness_fail` precondition, not a counted row, checks the doctored file still carries a mirror-anchored FROM; total stays 1596) (unit).
- Regression for #14288: given this PR's `web-platform-build`, when it runs on GitHub-hosted runners, then its log shows `pulling image mirror.gcr.io/moby/buildkit…` and `load metadata for mirror.gcr.io/library/node…` and no `pulling image moby/buildkit` / `load metadata for docker.io/` line (integration — AC6).
- Given the first post-merge release, when it builds, then the inline cache hits and the deploy does not re-pull (integration, AC12).

## Success Metrics

- Zero `toomanyrequests … registry-1.docker.io` failures in `web-platform-build` and release runs after merge.
- First post-merge release deploy time in line with the previous five.

## Dependencies & Risks

- `mirror.gcr.io` availability (no published SLA; no published retention promise for old digests).
  Posture: no fallback; re-run on a transient failure (CTO R9).
- **Rollback** is a FULL `git revert -m1 <merge>` (guards and census readers included): every reader now
  requires the mirror form (CTO A3), so a partial revert of only the Dockerfile or the workflows fails
  every guard. The work phase simulates the full revert once in a scratch worktree and records that
  Guard 1, Guard 2 and the census suites are green on it.
- A future rotation where the new digest is not yet on the mirror: wait, never fall back (runbook).
- ADR ordinal collision: ADR-350 is taken on a pushed branch; ADR-351 is re-probed across all remote refs before merge.
- Local builds on networks that block `*.gcr.io` now fail; the README line names the escape.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or
  omits the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- Re-resolve both digests on `mirror.gcr.io` at work time; `buildx-stable-1` may have moved past
  v0.35.2 by then — the pin stays v0.35.2 (it is what the release runs today), it does not follow the tag.
- Do not touch any `docker/build-push-action` step: `c4-likec4-version-pin.test.ts` allowlists the
  cli-tools step's `with:` keys exactly, and the release's comments pin attestation/cache behaviour.
- `community-argv.test.sh` prints an exact assertion total (1596); change patterns, not row counts.
- The A/B script never runs `docker login` at all: even into a throwaway `DOCKER_CONFIG`, an empty config
  lets docker pick the OS keyring as the default credential store, which overwrites an existing
  (possibly write-scoped) ghcr.io credential and outlives the temp dir. It uses a ghcr-only credential
  helper instead (Phase 4b).
- Run `markdownlint-cli2` on this plan and on `tasks.md` before committing.

## References & Research

- Failing run: <https://github.com/jikig-ai/soleur/actions/runs/49905621011>
- `docker/setup-buildx-action` v3.12.0 `driver-opts` input (multi-line list, passed to `docker buildx create --driver-opt`), verified locally (measurement 3)
- ADR-299 (inline registry cache), ADR-325 (Docker Hub iron-proxy edge), ADR-096 (zot)

## Addendum — 2026-12-17 (#14288, review of PR #14289)

- The `--dockerfile-control` mode of `buildkit-cache-ab.sh` produced the AC11 measurement above and was
  then removed by review finding S1: once this PR merges, no `docker.io` FROM exists for it to compare. The
  AC11 evidence stays in `.soleur/evidence/ab-run.log` and the PR body. The `--buildkit-*` mode remains for
  BuildKit rotations.
- The tool's INCONCLUSIVE line quoted above now starts with `VERDICT:` and names a next step instead of AC12.
- Registry claims re-measured 2026-12-17 (anonymous HEAD): `moby/buildkit:buildx-stable-1` and `:v0.35.2`
  both resolve to `sha256:806a47f6…` on Docker Hub; `mirror.gcr.io` serves both pinned digests (200), answers
  `tags/list` (200), and returns 404 for an absent digest.
