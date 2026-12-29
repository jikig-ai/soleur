# Tasks — feat-one-shot-iron-proxy-image-mirror-pr2

Plan: knowledge-base/project/plans/archive/20261202-001709-2026-12-01-feat-iron-proxy-image-mirror-digest-pin-plan.md

## Phase 0 — setup
- [x] 0.1 Open code-review overlap check for planned paths; record result.
- [x] 0.2 Re-run collision pre-check (#11637) and technical-ruling gate.

## Phase 1 — guards first (RED)
- [x] 1.1 Write apps/web-platform/test/infra/iron-proxy-image-pin.test.ts (Guards 1-4, own JS parser, compares with engine --mode print-pin) against the not-yet-existing sidecar/workflow; confirm RED.
- [x] 1.2 Register the suite in apps/web-platform/test/repo-wide-suites.ts; repo-wide-containment.test.ts passes.

## Phase 2 — pin and engine
- [x] 2.1 Create apps/web-platform/infra/iron-proxy-image.provenance.md (one Pin row: digest, upstream_repo, mirror_tag; source tag + commit; licence at commit; image.source label; retrieval date; no run ids).
- [x] 2.2 Add pointer line naming only the production sidecar path to the spike sidecar (no image ref; Pin row unchanged).
- [x] 2.3 Write scripts/iron-proxy-image-mirror.sh (exactly --mode mirror|verify|rehearse|print-pin; two hops; bounded retries; crane digest + per-child validate / attestation crane blob; assert_ghcr_private after the GHCR push and in verify, self-test in rehearse; per-target children=ok; IRON_PROXY_MIRROR_DONE targets=2).
- [x] 2.4 Write .github/workflows/iron-proxy-image-mirror.yml (jobs rehearse / mirror / verify; rehearse on a throwaway zot from zot-image.provenance.md; mirror and verify gated on event_name dispatch + main + mode, infra-privileged; verify skip-docker-login with ZOT_PULL_*; crane pinned curl+sha256sum+tar only, ubuntu-24.04 x64; bridge teardown copied verbatim; DONE-count step; summary).
- [x] 2.5 Guards GREEN; apply each mutation-matrix row once and record RED; must-PASS rows pass.
- [x] 2.6 actionlint, bash -n, shellcheck clean.

## Phase 3 — records
- [x] 3.1 knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md (NFR-034 + AP-012 section; run the legal grep and record command + count; Docker terms URL + date; licence at source commit).
- [x] 3.2 DPIA memo section 14 + frontmatter addendum_2026_12_01 (L4 wording); nothing else.
- [x] 3.3 nfr-register NFR-034 row (Partial).
- [x] 3.4 ADR-325 amendment via soleur:architecture.
- [x] 3.5 C4: read model.c4, views.c4, spec.c4; add dockerHub external system + CI read edge; C4 lint/build.
- [x] 3.6 File the squid host-to-docker.io C4 follow-up issue. (#13319)

## Phase 4 — ship
- [x] 4.1 Push; PR rehearsal job green with IRON_PROXY_MIRROR_DONE mode=rehearse.
- [ ] 4.2 review, resolve, qa, compound, ship (PR body: merge-effect first line, two operator ACTIONs, Ref #11637), postmerge.

## Post-merge (operator ACTIONs)
- [ ] A1 Run the iron-proxy image mirror workflow on main in mirror mode.
- [ ] A2 At least 3 h later, run it in verify mode; post both run ids, digests and visibility on #11637 (PR-3 writes them into the sidecar).
