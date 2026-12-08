---
title: "ADR-337 Stage 3 General Rollout — Founder Risk-Acceptance Addendum, Legal Disclosure Lockstep, and ADR-337 Status Update"
date: 2026-12-08
branch: feat-one-shot-adr337-kb-semantic-rollout
refs: [13311, 4206, 13364, 13365, 13366, 13390, 13702]
brand_survival_threshold: single-user incident
---

# Plan — ADR-337 Stage 3 General Rollout (`kb-semantic-search`)

## Scope

Complete the final external-customer rollout gates for ADR-337 Stage 3 hosted knowledge-base semantic search (`kb-semantic-search`) following live Flagsmith (`role-dev` + `role-prd` ON in `dev` & `prd`) and Doppler (`FLAG_KB_SEMANTIC_SEARCH=1` in `soleur/dev` & `soleur/prd`) enablement executed by the founder on `2026-12-08` UTC under recorded founder risk-acceptance (no external counsel retained at this stage).

### Target-user impact (`hr-weigh-every-decision-against-target-user-impact`)
- **Worst target-user experience if this fails silently or loudly:** Published legal notices (`soleur.ai/legal/*`) would inaccurately state that hosted semantic search is "switched off by default" after `role-prd` is live, or an inaccurate audit record could falsely claim external counsel cleared Trigger #1.
- **Mitigation:** Lockstep updates across all 6 canonical + Eleventy mirror legal notices (`privacy-policy`, `gdpr-policy`, `data-protection-disclosure`), `LEGAL_DOC_SHAS` re-pin, Art. 30 PA-2 append-only `Superseded` blockquote, strictly append-only founder risk-acceptance addendum in `knowledge-base/legal/audits/2026-12-counsel-review-13311.md` (with §9 provenance block and explicit Trigger #1 OPEN/deferred accounting), `compliance-posture.md` comment + Active Items row, and ADR-337 status update. Verified by all 6 local legal CI gates plus ship-time CLO attestation (`soleur:legal:clo`).

### Observability (`hr-observability-as-plan-quality-gate`)
- **Signals:** Flagsmith edge evaluation (`kb-semantic-search` ON for `role=dev` and `role=prd`), Doppler mirror (`FLAG_KB_SEMANTIC_SEARCH=1`), Sentry `feature: "kb-semantic-search"` (0 unresolved in last 24h), Better Stack `kb-semantic` logs (0 errors/warnings in last 1h), and deploy-blocking Layer 6 `run_kb_semantic_canary_probe` on `Web Platform Release`.
- **Discoverability test:** `doppler secrets get FLAG_KB_SEMANTIC_SEARCH -p soleur -c prd --plain` + Flagsmith edge evaluation + `soleur:postmerge` deploy health check (no SSH).

## Acceptance Criteria

1. Live flip verified: `kb-semantic-search` enabled for `role-dev` and `role-prd` in Flagsmith `dev` & `prd` (`live_at` `2026-12-08T06:50:48Z` / `2026-12-08T06:50:51Z`), `FLAG_KB_SEMANTIC_SEARCH=1` in Doppler `soleur/dev` & `soleur/prd`, live edge eval `True` across all 4 `(dev|prd) × (role=dev|role=prd)` combinations, Sentry 0 unresolved (24h), Better Stack 0 errors (1h).
2. Strictly append-only addendum appended to `knowledge-base/legal/audits/2026-12-counsel-review-13311.md` (0 deletions to signed frontmatter/body; 1 frontmatter pointer key `addendum_2026_12_08`; §9 provenance block quoting owner verbatim; Trigger #1 explicitly NOT cleared by external counsel and OPEN/deferred; Triggers #3 & #4 recorded discharged; live read-back evidence recorded).
3. `knowledge-base/legal/compliance-posture.md` updated with prepended `2026-12-08` HTML comment and new OPEN row in `## Active Compliance Items` tracking Trigger #1 external-counsel deferral.
4. Published legal notices (`docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` + byte-identical Eleventy mirrors in `plugins/soleur/docs/pages/legal/`), `apps/web-platform/lib/legal/legal-doc-shas.ts`, and `knowledge-base/legal/article-30-register.md` (PA-2 append-only `Superseded` blockquote) updated in lockstep per CLO rulings R1–R5 (`TC_VERSION` `2.6.1` and `docs/legal/terms-and-conditions.md` untouched).
5. `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md` Status updated from `adopting` to `active` for external customers (`role-dev` + `role-prd` live `2026-12-08` under recorded founder risk-acceptance; Trigger #1 external-counsel review deferred until retained), and stale default-OFF comment in `apps/web-platform/lib/feature-flags/server.ts` updated factually.
6. All local legal CI gates pass (`check-tc-document-sha.sh`, `lint-legal-scope-block-placement.sh`, `lint-legal-mirror-drift-baseline.sh`, `lint-legal-registers.sh`, `probe-legal-corpus-truth.sh`, `legal-doc-consistency.test.ts`, `legal-doc-shas-guard.test.ts`), ship-time CLO attestation passes, plan/spec archived before merge, and PR merged + postmerge verified live.
