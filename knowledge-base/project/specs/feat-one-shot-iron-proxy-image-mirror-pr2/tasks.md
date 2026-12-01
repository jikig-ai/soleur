# Tasks — feat-one-shot-iron-proxy-image-mirror-pr2

Plan: knowledge-base/project/plans/2026-12-01-feat-iron-proxy-image-mirror-digest-pin-plan.md

## Phase 0 — setup
- [ ] 0.1 Open code-review overlap check for planned paths; record result.
- [ ] 0.2 Re-run collision pre-check (#11637) and technical-ruling gate.

## Phase 1 — guards first (RED)
- [ ] 1.1 Write apps/web-platform/test/infra/iron-proxy-image-pin.test.ts (Guards 1-4) against the not-yet-existing sidecar/workflow; confirm RED.

## Phase 2 — pin and engine
- [ ] 2.1 Create apps/web-platform/infra/iron-proxy-image.provenance.md (pin, source tag + commit, licence at commit, retrieval date, empty Mirror runs table).
- [ ] 2.2 Add pointer line to the spike sidecar (Pin row unchanged).
- [ ] 2.3 Write scripts/iron-proxy-image-mirror.sh (mirror|verify|rehearse; PIN_RE; bounded retries; digest + validate; visibility in verify; IRON_PROXY_MIRROR_DONE).
- [ ] 2.4 Write .github/workflows/iron-proxy-image-mirror.yml (pull_request rehearsal; dispatch main-only infra-privileged; crane pin; bridge; DONE-count step; summary).
- [ ] 2.5 Guards GREEN; apply each mutation-matrix row once and record RED; must-PASS rows pass.
- [ ] 2.6 actionlint, bash -n, shellcheck clean.

## Phase 3 — records
- [ ] 3.1 knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md (NFR-034 + AP-012 section; run the legal grep and record command + count; Docker terms URL + date; licence at source commit).
- [ ] 3.2 DPIA memo section 14 + frontmatter addendum_2026_12_01 (L4 wording); nothing else.
- [ ] 3.3 nfr-register NFR-034 row (Partial).
- [ ] 3.4 ADR-325 amendment via soleur:architecture.
- [ ] 3.5 C4: read model.c4, views.c4, spec.c4; add dockerHub external system + CI read edge; C4 lint/build.
- [ ] 3.6 File the squid host-to-docker.io C4 follow-up issue.

## Phase 4 — ship
- [ ] 4.1 Push; PR rehearsal job green with IRON_PROXY_MIRROR_DONE mode=rehearse.
- [ ] 4.2 review, resolve, qa, compound, ship (PR body: merge-effect first line, two operator ACTIONs, Ref #11637), postmerge.

## Post-merge (operator ACTIONs)
- [ ] A1 Run the iron-proxy image mirror workflow on main in mirror mode.
- [ ] A2 At least 3 h later, run it in verify mode; then record both run ids in the sidecar (follow-up PR).
