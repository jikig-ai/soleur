# Tasks: ci — pull BuildKit and the node base image from mirror.gcr.io (#14288)

Plan: `knowledge-base/project/plans/2026-12-16-ci-eliminate-unauthenticated-docker-hub-pulls-plan.md`

## Phase 1: Setup

- [x] 1.1 Re-resolve both digests on `mirror.gcr.io` and `registry-1.docker.io` (anonymous HEAD); confirm `moby/buildkit:v0.35.2` = `sha256:806a47f6…` and `library/node` index = `sha256:83079001…`; save command + output for the PR body
- [x] 1.2 Re-probe the ADR ordinal across every remote ref (ADR-351 provisional)

## Phase 2: Core Implementation

- [x] 2.1 Write Guard 1 first (RED): checker `plugins/soleur/test/lib/check-buildx-pins.sh` (step-scoped, indentation-aware boundary, clauses 1-6, failure-message contract)
  - [x] 2.1.1 Unit suite `plugins/soleur/test/ci-buildx-mirror-pin.test.sh` over synthetic heredoc trees (fake digest, tag v0.0.0): 23 mutation rows, six must-PASS shapes, harness rows (a)-(d) incl. the checker-mutant audit in the header
  - [x] 2.1.2 Live suite `plugins/soleur/test/ci-buildx-mirror-pin-live.test.sh` over `git ls-files` + clauses 5-6 via `git grep`; prints `<N> setup-buildx steps checked`
  - [x] 2.1.3 `scripts/lib/test-affected-paths.sh`: live label in `ALWAYS_ON_SUITES`; unit label edge-declared on `.github/workflows/` and `.github/actions/`; run `scripts/lint-orphan-test-suites.sh`
- [x] 2.2 Write the Guard 2 rows first (RED): `dockerfile-pqc-runtime-floor.test.ts` strict `TRIXIE_PIN_RE`, `it.each` matrix rows 1-3, 5-7 with reason assertions, fixture moves per plan Phase 3
- [x] 2.3 Add the `driver-opts: image=mirror.gcr.io/moby/buildkit:v0.35.2@sha256:806a47f6…` line + comment (digest decides, tag informational, runbook path) to the four setup-buildx steps (ci.yml, reusable-release.yml, build-inngest-config-bundle.yml, egress-chain-measure.yml)
- [x] 2.4 Rewrite the three Dockerfile FROMs to `mirror.gcr.io/library/node:24-trixie-slim@sha256:83079001…`; line-2 comment tail points at the runbook and contains no `docker.io`
- [x] 2.5 Census rows 3-9 in the same commit as 2.4
  - [x] 2.5.1 `iron-proxy-image-pin.test.ts` strict `nodeFrom` + "deps base reverts" row
  - [x] 2.5.2 `c4-likec4-version-pin.test.ts` strict `NODE_DIGEST_FROM`, `DIGEST`/`cliFrom` fixtures, all-bare case
  - [x] 2.5.3 `in-image-copy-src.test.sh` assertion 9 on the mirror form
  - [x] 2.5.4 `community-argv.test.sh` five sites; total stays 1596; mirror-anchor precondition as `harness_fail`
  - [x] 2.5.5 `egress-injector-spike/lib/bringup.sh` sed parses the mirror form only
  - [x] 2.5.6 both `*-verify-in-image.sh` helpers `IMG=` defaults
- [x] 2.6 `apps/web-platform/scripts/buildkit-cache-ab.sh` + `buildkit-cache-ab.test.sh`: refuse CI; script-owned `$SCRATCH`; no `docker login` (ghcr-only credential helper); `git archive` contexts; digest-pinned `--cache-from`; `timeout --foreground`; ordered single-run cleanup; exit 0/1/2/3 with cache-import failure = 3; the eight minimum test cases in plan Phase 4b
- [x] 2.7 Runbook `knowledge-base/engineering/operations/runbooks/build-image-pin-rotation.md` (resolve on Docker Hub, confirm on mirror, `imagetools inspect` tag/digest agreement, six follower sites, A/B for BuildKit bumps only, full-revert rollback)
- [x] 2.8 ADR-351 via `soleur:architecture`; C4 `gcrMirror` system + `github -> gcrMirror` edge + `views.c4` includes
- [x] 2.9 `apps/web-platform/README.md` line (verify the `--build-context` override first)

## Phase 3: Testing

- [ ] 3.1 Affected gate: Guard 1, the vitest files above, `in-image-copy-src.test.sh`, `community-argv.test.sh`, `reusable-release-push-failed-marker.test.sh`, `scripts/ci-draft-light.test.sh`, `buildkit-cache-ab.test.sh`, the four C4 suites
- [x] 3.2 Reverse-mutation check: revert each strict regex once and confirm its new row goes RED (record in PR body)
- [x] 3.3 Commit, then run `buildkit-cache-ab.sh --dockerfile-control origin/main`; paste output (exit 2 → record INCONCLUSIVE); check the Docker client config hash and keyring listings unchanged; keep PR draft if it cannot run
- [x] 3.4 Simulate the full `git revert` in a scratch worktree; Guard 1, Guard 2 and census suites green
- [ ] 3.5 CI's required `test` check on the pushed head; read this PR's `web-platform-build` log per AC6
- [x] 3.6 #7288 comment (runbook link, BuildKit pin) and ONE deferral tracker issue; link from PR body
- [ ] 3.7 Post-merge AC12 via `soleur:postmerge`
