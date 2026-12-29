---
title: "legal: realign legal-page product description away from Company-as-a-Service and add homepage-waitlist disclosure"
type: feat
date: 2026-12-13
slug: feat-realign-legal-docs-segment-b-waitlist
branch: feat-one-shot-14087-legal-caas-waitlist-disclosure
issue: 14087
closes: 14087
priority: p1
domain: legal
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# legal: realign legal-page product description away from Company-as-a-Service and add homepage-waitlist disclosure

> Spec lacks valid `lane:` — defaulted to `cross-domain` (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-13
**Sections enhanced:** Proposed Solution (L4, L5, L6), Implementation Phases (1, 2, 4, 5), Observability, Guard Contract, Acceptance Criteria (AC-1, AC-4, AC-8, AC-9), Domain Review, Test Scenarios (TS-1–TS-8)
**Research & review agents used:** `soleur:legal:clo` (initial rulings L1–L6 + deepen-plan legal audit), `soleur:marketing:cmo`, `soleur:product:cpo` (plan sign-off), `soleur:product:spec-flow-analyzer`, `research` (learnings & codebase census), `soleur-plan-reviewer-eng` (Code Simplicity + TypeScript + Architecture + §4.45 Verify-the-Negative)

### Key Improvements
1. **Cross-section Buttondown retention parity (CLO deepen-plan audit):** Added 3 verified byte-identical sibling retention sites (`docs/legal/privacy-policy.md` §7, `docs/legal/gdpr-policy.md` §8.3, `docs/legal/data-protection-disclosure.md` §2.3(e) + mirrors) so no retention section contradicts the 15 January 2027 purge schedule for retired `pricing-waitlist` and `homepage-waitlist` tags, and aligned GDPR §3.6 / §10 item 6 with the dual-tag opt-in caveat.
2. **Preflight Check 10 & Vitest runner compliance (Engineering review P0s):** Replaced `discoverability_test.command` (`&&` shell-active operator forbidden by Check 10 Step 10.5) with the verified zero-operator probe `bash scripts/probe-legal-corpus-truth.sh` (`expected_output: "CORPUS-OK"`, measured 0.693s, `probe-verb-gate.sh` exit 0); fixed `apps/web-platform` test runner invocations from `pnpm ... test` (missing lockfile + watch mode) to `npm --prefix apps/web-platform run test:ci -- ...` (`vitest run`).
3. **Non-vacuous Guard 1 Phase 1 wiring:** Wired Guard Contract Mutation #4 (`withTempDir` + `scanSite` two-page second-member test) and a live `SCAN.scanned` membership assertion over `legal/index.html` + all 9 `legal/<slug>/index.html` pages directly into Phase 1 test edits; widened AC-1 grep to cover Unicode hyphens (`U+2010`/`U+2011`/`U+2013`).
4. **CPO-1 deferral discharged (#14130):** Filed tracked GitHub issue **#14130** (`Post-MVP / Later`, pre-Wave-3 onboarding) for the stale plugin-only card summaries on `plugins/soleur/docs/pages/legal.njk` without expanding PR #14128 into `.njk` UI surfaces.

### New Considerations Discovered
- `scripts/lint-legal-registers.sh` `DETERMINATION_PATTERN` (`4(12)`, `33(5)`, `Art. 33`, `Article 33`, `Article 4(12)`) applies to all `knowledge-base/legal/audits/*.md`; `2026-12-counsel-review-14087.md` expresses the no-breach status in plain prose matching `13310`/`13311`.
- All 7 edited canonical `**Last Updated:**` lines were verified live via `scripts/lib/legal-normalise.sh` to have **zero** pre-existing mirror drift, confirming lockstep prepends pass `lint-legal-mirror-drift-baseline.sh` without `CONTENT CHANGED`.
- Public `**Last Updated:**` notes omit GitHub issue/PR numbers (`2026-05-12-public-legal-doc-annotations-no-pr-numbers.md`), reserving `#14087` / `#14091` / `PR #14128` merge-conditioning for internal `knowledge-base/legal/**` records; PR body must document the Tier 2 classification rationale per `tc-version-bump-policy.md`.

## Overview

This plan implements **#14087** and **CLO condition 7 of #14091** (Ref **#13980**) in one atomic PR (**PR #14128**):

1. **CLO condition 7 of #14091 (legacy waitlist disclosure):** Disclose the previously omitted legacy `homepage-waitlist` Buttondown tag alongside `pricing-waitlist` — explicitly marking both retired and scheduled to be purged by 15 January 2027 — across Privacy Policy (§4.6, §5.3), GDPR Policy (§3.6, §10 item 6), Data Protection Disclosure (§4.2 Buttondown row), both Eleventy mirrors, `knowledge-base/legal/article-30-register.md` (PA-6 and Vendor / Sub-Processor Mapping, append-only), and `knowledge-base/legal/compliance-posture.md` (Buttondown LLC row, preserving `Vendor` and `DPA Status` parity columns for `scripts/lint-encryption-posture.py`).
2. **#14087 (Segment B legal corpus realignment & Guard 1 `LEGAL_PREFIX` removal):** Realign all product descriptions in `docs/legal/**` and `plugins/soleur/docs/pages/legal/**` away from `"Company-as-a-Service"` (and legacy `"full-stack AI organization"` / `"solo founders"` wording) to Soleur's Segment B positioning (**"AI Engineering Department led by a persistent AI CTO for SaaS founders"**), while preserving the harness-neutral Plugin definition (`supported AI coding CLIs (including Claude Code, Grok Build, Codex, and Devin CLI)`). Reword the two non-CaaS Guard 1 banned-claim collisions exposed on `/legal/*` (`cookie-policy.md` §3.3 `"secures"` and `data-protection-disclosure.md` §8.1(a) `"GDPR-compliant"`), execute CLO-ruled `TC_VERSION` Tier 2 PATCH bump (`2.6.1` -> `2.6.2`) with unconditional SHA repinning across `tc-version.ts`, `legal-doc-shas.ts`, seed scripts, and `compliance-posture.md`, record the internal v1 CLO counsel-review audit at `knowledge-base/legal/audits/2026-12-counsel-review-14087.md`, and **completely remove** the `LEGAL_PREFIX` claim exemption from Guard 1 (`plugins/soleur/test/segment-b-positioning-guard.test.ts`).
3. **Full legal & positioning CI-gate compliance:** Keep all five `docs/legal/**` CI gates (`lint-legal-scope-block-placement.sh`, `lint-legal-mirror-drift-baseline.sh`, `check-tc-document-sha.sh`, `legal-doc-consistency.test.ts`, `segment-b-positioning-guard.test.ts`), `lint-legal-registers.sh`, `lint-encryption-posture.py`, `published-retention.test.ts`, `accept-terms-copy-regression.test.tsx`, `soleur:gdpr-gate`, and `soleur:legal:clo` green.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## Research Insights

### Premise Validation (Phase 0.6)

- **#14087** (`gh issue view 14087`): `OPEN` — *"legal: realign legal-page product description away from Company-as-a-Service (CLO-reviewed)"*, Ref #13980.
- **#14091** (`gh issue view 14091 --json comments`): `OPEN` — Wave 2b post-merge tracker carrying CLO consent ruling (2026-12-13, `send-ok-with-conditions`). Condition 6 retires `pricing-waitlist` + `homepage-waitlist` within 30 days (draft email `em_47ngazb8ap898b9cd71374d361` states deletion by **15 January 2027**). Condition 7 requires adding `homepage-waitlist` to Privacy Policy §4.6/§5.3, GDPR Policy (lawful basis + Art. 30 PA-6), DPD Buttondown row, and `compliance-posture.md` Buttondown row before or alongside the send.
- **#13980**: `OPEN` — *"feat: Segment B ICP & MVP company-wide realignment (Waves 1-4)"*.
- **Collision pre-check (`collision-precheck.sh`)**: Open PR #14128 is this branch (`feat-one-shot-14087-legal-caas-waitlist-disclosure`, `isDraft: true`) — zero foreign PR collision.
- **Path correction from #14087 issue body**: The issue body cited `plugins/soleur/docs/legal/**` and `knowledge-base/legal/` for the canonical/mirror pair; actual tracked paths in the worktree are `docs/legal/*.md` (canonical, 9 files) and `plugins/soleur/docs/pages/legal/*.md` (Eleventy mirrors, 9 files), with registers in `knowledge-base/legal/{article-30-register,compliance-posture}.md` and audits in `knowledge-base/legal/audits/`.
- **Live corpus scan against Guard 1 (`BANNED` + `CAAS_OFFER` + `CAAS_ANY`)**:
  - 6 docs carry CaaS references (canonical + mirror): `terms-and-conditions.md` (subtitle + §1), `privacy-policy.md` (§1), `gdpr-policy.md` (subtitle + §1), `cookie-policy.md` (subtitle + §1), `acceptable-use-policy.md` (subtitle), `disclaimer.md` (subtitle + intro). `gdpr-policy.md` (§1, §12) and `cookie-policy.md` (§1) also carry legacy `"full-stack AI organization"` / `"solo founders"` wording.
  - 2 docs carry non-CaaS `BANNED` collisions exposed when `LEGAL_PREFIX` is removed: `cookie-policy.md` §3.3 (`"The Supabase PKCE code verifier cookie listed above secures this exchange."` -> `secures`) and `data-protection-disclosure.md` §8.1(a) (`"Article 28 GDPR-compliant data processing terms"` -> `compliance-claim`).
  - `individual-cla.md`, `corporate-cla.md`, and `plugins/soleur/docs/pages/legal.njk` have **zero** Guard 1 hits.
- **Live mirror-drift baseline (`scripts/lib/legal-normalise.sh`)**: Measured across all 9 pairs — `acceptable-use-policy`, `cookie-policy`, `disclaimer`, `individual-cla`, `terms-and-conditions` have **0 diff lines**; `data-protection-disclosure` has 3 diff lines (PR-H HTML comment at bottom); `privacy-policy` has 26 diff lines; `gdpr-policy` has 59 diff lines. Verified directly via `diff <(normalize_canonical ... | collapse | grep '^\*\*Last [Uu]pdated:') <(normalize_plugin ... | collapse | grep '^\*\*Last [Uu]pdated:')` that **zero** of our target lines (including all 7 `**Last Updated:**` lines) currently drift.
- **ADR check**: Checked `knowledge-base/engineering/architecture/decisions/` (`ADR-345-beta-application-intake.md`, `ADR-343`, `ADR-032`). No architectural decision or C4 change is introduced; all mechanisms reuse existing CI gates and legal registers.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**
1. Every published `/legal/*` page and its canonical `docs/legal/*.md` source describes Soleur consistently with Segment B positioning ("AI Engineering Department led by a persistent AI CTO for SaaS founders") and makes no Guard 1 banned claim or CaaS-as-current-offer statement.
2. Every published privacy/GDPR/DPD notice and internal Art. 30 / compliance register accurately discloses both legacy Buttondown waitlist tags (`pricing-waitlist` and `homepage-waitlist`) as retired and scheduled to be purged by 15 January 2027.
3. Terms & Conditions acceptance demonstrability (`TC_VERSION`, `TC_DOCUMENT_SHA`, `TC_BUMP_METADATA`, seed scripts, `compliance-posture.md`) and non-T&C SHA pins (`LEGAL_DOC_SHAS`) reflect the updated canonical files and CLO Tier classification.
4. Guard 1 (`plugins/soleur/test/segment-b-positioning-guard.test.ts`) enforces CaaS and banned-claim rules over `/legal/*` with no blanket `LEGAL_PREFIX` exemption, preventing future regressions.
5. An internal v1 CLO counsel-review audit record exists at `knowledge-base/legal/audits/2026-12-counsel-review-14087.md` conditioned on merge of PR #14128, passing `scripts/lint-legal-registers.sh`.

**Cut List (mechanisms avoided because existing mechanisms already cover the property):**
- *New narrow `LEGAL_PREFIX` allowlist regex in Guard 1* -> Property 1 & 4 -> Cut; CLO Ruling L3 rewords the two non-CaaS collisions (`secures` in Cookie Policy §3.3 and `GDPR-compliant` in DPD §8.1(a)), allowing complete deletion of `LEGAL_PREFIX` from `segment-b-positioning-guard.test.ts`.
- *Editing `plugins/soleur/docs/pages/legal.njk` card summaries* -> Not in #14087 or #14091 scope (`legal.njk` has 0 CaaS/banned-claim/waitlist hits; touching `.njk` unnecessarily trips the UI-surface wireframe gate `wg-ui-feature-requires-pen-wireframe`) -> Cut and tracked in GitHub issue **#14130** (`Post-MVP / Later`, per CPO-1 sign-off condition).
- *Adding breach-register `NOT_TRANSCRIBED` waiver + `breach-register.md` Excluded entry* -> Property 5 -> Cut; following the `2026-12-counsel-review-13310.md` / `13311.md` precedent, `2026-12-counsel-review-14087.md` records the no-breach status without triggering `scripts/lint-legal-registers.sh`'s `DETERMINATION_PATTERN` (`4(12)`, `33(5)`, `Art. 33`, `Article 33`).

### Key Institutional Learnings Applied

1. **Buttondown transfer mechanism is EU SCCs Module 2 ONLY** (`knowledge-base/project/learnings/2026-03-18-buttondown-gdpr-transfer-mechanism-sccs-only.md`): Never attribute EU-US DPF to Buttondown.
2. **Eleventy mirror dual-date rule** (`2026-03-20-eleventy-mirror-dual-date-locations.md`): Every mirror carries both `<section class="page-hero">` `<p>Effective ... | Last Updated <Date></p>` and body `**Last Updated:** <Date>`. Update both in lockstep with canonical body `**Last Updated:**`.
3. **Legal doc triple lockstep** (`2026-05-29-legal-doc-triple-lockstep-and-rpc-grants-invoker-before-definer.md`): Canonical edit + Eleventy mirror sync + `LEGAL_DOC_SHAS` / `TC_DOCUMENT_SHA` repin in the same PR.
4. **TC_VERSION parity surfaces** (`2026-03-20-tc-version-enforcement-surface-parity.md`): Moving `TC_VERSION` requires updating `apps/web-platform/lib/legal/tc-version.ts` (`TC_VERSION`, `TC_DOCUMENT_SHA`, `TC_BUMP_METADATA`), `apps/web-platform/scripts/seed-dev-users.sh`, `apps/web-platform/scripts/seed-qa-user.sh`, and `knowledge-base/legal/compliance-posture.md` (`Terms & Conditions` bare semver cell). `seed-live-verify-user.sh` auto-derives via `sed` (keep `export const TC_VERSION = "2.6.2";` single-line and exactly one 64-hex literal in `TC_DOCUMENT_SHA`).
5. **Paraphrase-only amendment notes vs Guard 1** (`2026-10-27-legal-correction-notes-quote-the-phrase-they-remove.md`): Once `LEGAL_PREFIX` is removed, Guard 1 scans `**Last Updated:**` history text on built `/legal/*` pages. Never quote `"Company-as-a-Service"`, `"CaaS"`, `"GDPR-compliant"`, or `"secures"` inside any `**Last Updated:**` note (CLO Ruling L6).
6. **Public legal doc annotations: no PR numbers** (`2026-05-12-public-legal-doc-annotations-no-pr-numbers.md`): Never embed PR numbers (e.g., `PR #14128`) or commit SHAs in public `docs/legal/*.md` or Eleventy mirrors; reserve `PR #14128` merge-conditioning for internal `knowledge-base/legal/**` records.
7. **Single `**Last Updated:**` line & exact marker preservation** (`apps/web-platform/test/legal-acceptance/published-retention.test.ts`): In `privacy-policy.md`, `gdpr-policy.md`, and `data-protection-disclosure.md`, prepend the December 13, 2026 entry onto the single existing `**Last Updated:**` line without splitting lines, dropping prior `Previous:` entries, or altering any `[DRAFT — pending CLO/counsel review]` markers.
8. **`lint-encryption-posture.py` Vendor DPA parity**: In `knowledge-base/legal/compliance-posture.md` `## Vendor DPA Status`, keep `Buttondown LLC` in column 1 and `AUTO` (with no `verification pending` or `[... superseded ...]`) in column 2; append the #14091 Condition 7 amendment to column 6 (`Notes`) only.
9. **`lint-legal-registers.sh` `DETERMINATION_PATTERN`**: Never write `4(12)`, `33(5)`, `Art. 33`, `Article 33`, or `Article 4(12)` inside `knowledge-base/legal/audits/2026-12-counsel-review-14087.md` unless adding paired `NOT_TRANSCRIBED` + `breach-register.md` entries; follow the `2026-12-counsel-review-13310.md` / `13311.md` non-breach format.

### Open Code-Review Overlap (Phase 1.7.5)

Checked 200 open `code-review` issues against every planned path:
- **#14067** (*review: document local CLI provider-skills hydrate outbound GitHub requests in docs/legal/\* and mirrors*) — **Acknowledge:** Unrelated provider-skills CLI hydration disclosure concern; remains open for its own cycle.
- **#8436** (*review: Convergence CCLA execution docs — evidence for PR #8432*) — **Acknowledge:** Touches Corporate CLA only (`corporate-cla.md` is untouched by this PR); remains open.
- **#14066** (*review: gate sync-providers check-updates on scoped content diff and emit modified_count*) — **Acknowledge:** Unrelated provider-skills sync script; remains open.

### Plan-Time GDPR Gate Output (Phase 2.7 — `soleur:gdpr-gate`)

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

- **`GDPR-Art-6` (Pass — 0 findings):** No new DB columns or processing activities introduced. Disclosed `homepage-waitlist` and `pricing-waitlist` tags rest on Art. 6(1)(a) consent (double opt-in) for email and Art. 6(1)(f) legitimate interest for Buttondown technical metadata, consistent with existing PA-6.
- **`GDPR-Art-5e` (Pass — 0 findings):** Retention for both retired waitlist tags (`pricing-waitlist`, `homepage-waitlist`) is narrowed from indefinite-until-unsubscribe to a hard scheduled purge by **15 January 2027**, aligned across Privacy Policy §4.6/§5.3, GDPR Policy §3.6/§10 item 6, DPD §4.2, Art. 30 PA-6(f), and `compliance-posture.md`.
- **`GDPR-Art-17` / `GDPR-Art-17-caller` (Pass — 0 findings):** No new FK or migration; unsubscribe/erasure channel (`<legal@jikigai.com>` + Buttondown unsubscribe) preserved alongside the scheduled 15 January 2027 deletion.
- **`GDPR-Chapter-V` (Pass — 0 findings):** No new non-EEA sub-processor; Buttondown LLC remains disclosed under EU SCCs Module 2 ONLY (Decision (EU) 2021/914 — never DPF) in `compliance-posture.md` Vendor DPA Status and Art. 30 PA-6(e).
- **`GDPR-Art-9` (Pass — 0 Critical findings):** No Art. 9 special-category data columns or processing introduced.
- **Advisory (`LC-01` / `LC-02`):** Ensure `/accept-terms` re-acceptance banner (`TC_BUMP_METADATA`) clearly communicates the clarifying Tier 2 T&C change (`2.6.1` -> `2.6.2`), and retain the post-merge tracking trigger on #14091 Condition 6 to append the actual purge execution date to PA-6(f) and `compliance-posture.md` on or before 15 January 2027.

## Problem Statement / Motivation

1. Following Wave 2b (PR #14082, Ref #13980), every marketing surface on `soleur.ai` positions Soleur as **Your AI Engineering Department, led by a persistent AI CTO, for SaaS founders** (with Company-as-a-Service confined to explicitly badged Phase 2+ vision pages). However, six published legal pages (`/legal/terms-and-conditions/`, `/legal/privacy-policy/`, `/legal/gdpr-policy/`, `/legal/cookie-policy/`, `/legal/acceptable-use-policy/`, `/legal/disclaimer/`) still describe Soleur as a `"Company-as-a-Service Platform"`, and Guard 1 (`plugins/soleur/test/segment-b-positioning-guard.test.ts`) carries a temporary `LEGAL_PREFIX` claim exemption tracked by **#14087**.
2. During the Wave 2b post-merge CLO consent review (**#14091**, 2026-12-13), the CLO identified a GDPR Art. 13 / Art. 30 disclosure gap (Condition 7): the legacy `homepage-waitlist` Buttondown tag was omitted from Privacy Policy §4.6/§5.3, GDPR Policy §3.6/§10 item 6, DPD §4.2 Buttondown row, Article 30 PA-6, and `compliance-posture.md`, and must be disclosed with its retired / scheduled-purge-by-15-January-2027 posture alongside `pricing-waitlist` before or alongside sending the withdrawal notice draft `em_47ngazb8ap898b9cd71374d361`.

## Proposed Solution (Binding Internal v1 CLO Rulings L1–L6)

All six legal design rulings were obtained from `soleur:legal:clo` on 2026-12-13 (persisted in `knowledge-base/project/specs/feat-one-shot-14087-legal-caas-waitlist-disclosure/decision-challenges.md`):

### Ruling L1 — `TC_VERSION` Bump Tier & Per-Document Classification
- **`docs/legal/terms-and-conditions.md`: Tier 2 (Clarifying) -> PATCH bump `TC_VERSION` `2.6.1` -> `2.6.2`**, refresh `TC_DOCUMENT_SHA`, update `TC_BUMP_METADATA`, update `seed-dev-users.sh` and `seed-qa-user.sh` to `"2.6.2"`, and update `compliance-posture.md` `Terms & Conditions` row to `2.6.2` / `2026-12-13`.
  - Exact `TC_BUMP_METADATA` in `apps/web-platform/lib/legal/tc-version.ts`:
    ```ts
    export const TC_VERSION = "2.6.2";
    export const TC_BUMP_METADATA = {
      lastUpdated: "December 13, 2026",
      substantiveChange:
        "§1 Product description: Soleur is described as an AI Engineering Department rather than a broader multi-department platform (no change to your rights or obligations)",
      fullTermsUrl: "https://soleur.ai/pages/legal/terms-and-conditions.html",
    } as const;
    ```
    *(Verified: starts with `§`, zero internal periods, matches `/^[§A-Z][^.]{9,}$/` in `accept-terms-copy-regression.test.tsx`, zero Guard 1 triggers.)*
- **Non-T&C tiers (unconditional `LEGAL_DOC_SHAS` refresh + mirror sync for all 6):**
  - **Tier 1 (Material):** `privacy-policy.md`, `gdpr-policy.md`, `data-protection-disclosure.md` (adds previously omitted `homepage-waitlist` tag + shortened/bounded 15 January 2027 purge retention).
  - **Tier 2 (Clarifying):** `cookie-policy.md`, `acceptable-use-policy.md`, `disclaimer.md` (product-description & claim-precision edits; no rights/obligation/processing changes).
  - **Untouched:** `individual-cla.md`, `corporate-cla.md`.

### Ruling L2 — Approved Segment B Product-Description Replacements (Canonical + Eleventy Mirrors)
Apply identically to each `docs/legal/<doc>.md` and `plugins/soleur/docs/pages/legal/<doc>.md` (preserving `supported AI coding CLIs (including Claude Code, Grok Build, Codex, and Devin CLI)` verbatim everywhere):

1. **`terms-and-conditions.md`** (enrolled in `BODY_EQUIVALENCE_DOCS`):
   - Subtitle (canon L10 / mirror L19): `**Soleur -- Company-as-a-Service Platform**` -> `**Soleur -- AI Engineering Department**`
   - §1 (canon L20 / mirror L29):
     > `These Terms & Conditions ("Terms") govern your access to and use of the Soleur platform ("Soleur," "the Plugin," "the Service") and the Soleur Web Platform at app.soleur.ai ("the Web Platform"), AI Engineering Department software and hosted services (led by a persistent AI CTO for SaaS founders) developed and maintained by Jikigai ("we," "us," "our"), a company incorporated in France with its registered office at 25 rue de Ponthieu, 75008 Paris, France. Soleur is also distributed as a locally installed plugin for supported AI coding CLIs (including Claude Code, Grok Build, Codex, and Devin CLI) that provides AI agents, skills, commands, and a compounding knowledge base for structured software development workflows. The Web Platform is a cloud-hosted companion service providing account management, workspace environments, and subscription services.`
     *(Note: harmonizes CMO's brand-guide check by using `AI agents` instead of `AI-powered agents` with zero contractual-scope difference.)*
2. **`privacy-policy.md`**:
   - §1 (canon L59 / mirror L68):
     > `This Privacy Policy describes how Jikigai ("we," "us," or "our"), operator of Soleur (an AI Engineering Department led by a persistent AI CTO for SaaS founders), handles information in connection with the Soleur plugin ("the Plugin"), a locally installed plugin for supported AI coding CLIs (including Claude Code, Grok Build, Codex, and Devin CLI) providing agents, skills, commands, and a knowledge base for structured software development workflows, the Soleur documentation website located at soleur.ai ("the Docs Site"), and the Soleur Web Platform at [app.soleur.ai](https://app.soleur.ai) ("the Web Platform").`
3. **`gdpr-policy.md`**:
   - Subtitle (canon L10 / mirror L19): `**Soleur -- Company-as-a-Service Platform**` -> `**Soleur -- AI Engineering Department**`
   - §1 (canon L63 / mirror L72):
     > `This GDPR Policy explains how Jikigai ("we", "us", "our"), operator of Soleur, approaches data protection and privacy in compliance with the General Data Protection Regulation (EU) 2016/679 ("GDPR") and related European data protection legislation. Soleur provides an AI Engineering Department led by a persistent AI CTO for SaaS founders and small teams, and is also delivered as a locally installed plugin for supported AI coding CLIs (including Claude Code, Grok Build, Codex, and Devin CLI), providing specialist AI engineering agents, skills, and a compounding knowledge base for SaaS founders, small teams, and technical builders.`
   - §12 Children's Data (canon L805 / mirror L801):
     > `Soleur is designed for professional use by SaaS founders, small teams, and technical builders. It is not directed at children under the age of 16. We do not knowingly collect personal data from children. The only personal data collected by the Docs Site is email addresses voluntarily provided by newsletter subscribers, and no specific age-verification mechanism is implemented for this collection beyond the double opt-in confirmation process.`
4. **`cookie-policy.md`**:
   - Subtitle (canon L10 / mirror L19): `**Soleur -- Company-as-a-Service Platform**` -> `**Soleur -- AI Engineering Department**`
   - §1 para 1 (canon L16 / mirror L25):
     > `This Cookie Policy explains how Jikigai ("we," "us," or "our"), operator of Soleur, uses cookies and similar tracking technologies on our documentation website at [soleur.ai](https://soleur.ai), our web platform at [app.soleur.ai](https://app.soleur.ai), and in connection with our AI Engineering Department platform (the "Service"). This policy is designed to comply with the EU General Data Protection Regulation (GDPR), the ePrivacy Directive, and applicable US privacy laws.`
   - §1 para 2 (canon L18 / mirror L27):
     > `Soleur provides an AI Engineering Department led by a persistent AI CTO for SaaS founders and small teams, and is also distributed as a locally installed plugin for supported AI coding CLIs (including Claude Code, Grok Build, Codex, and Devin CLI) providing specialist AI engineering agents, skills, and a compounding knowledge base for SaaS founders, small teams, and technical builders.`
5. **`acceptable-use-policy.md`** (enrolled in `BODY_EQUIVALENCE_DOCS`):
   - Subtitle (canon L11 / mirror L19): `**Soleur -- Company-as-a-Service Platform**` -> `**Soleur -- AI Engineering Department**`
   - Canonical YAML frontmatter: `last-updated: 2026-12-13`.
6. **`disclaimer.md`** (enrolled in `BODY_EQUIVALENCE_DOCS`):
   - Subtitle (canon L10 / mirror L19): `**Soleur -- Company-as-a-Service Platform**` -> `**Soleur -- AI Engineering Department**`
   - Opening scope paragraph (canon L16 / mirror L25):
     > `This Disclaimer / Limitation of Liability ("Disclaimer") governs your use of Soleur, an AI Engineering Department platform (led by a persistent AI CTO for SaaS founders) provided through the Soleur Web Platform and as a source-available plugin for supported AI coding CLIs (including Claude Code, Grok Build, Codex, and Devin CLI) (the "Platform," "Software," or "Service"), operated by Jikigai ("we," "us," or "our"). By accessing or using the Platform, you acknowledge that you have read, understood, and agree to be bound by this Disclaimer.`

### Ruling L3 — Non-CaaS Guard 1 Collisions & Complete Removal of `LEGAL_PREFIX`
1. **`docs/legal/cookie-policy.md` §3.3 (canon L48 / mirror L57):**
   - Before: `The Supabase PKCE code verifier cookie listed above secures this exchange.`
   - After: `The Supabase PKCE code verifier cookie listed above binds the OAuth exchange to your browser session to help protect against authorization-code interception.`
2. **`docs/legal/data-protection-disclosure.md` §8.1(a) (canon L472 / mirror L481):**
   - Before: `- **(a)** This DPD has been updated with Article 28 GDPR-compliant data processing terms (see Sections 2.1b, 2.3(f)-(h), and 4.2). **FULFILLED.**`
   - After: `- **(a)** This DPD has been updated with GDPR Article 28 data processing terms (see Sections 2.1b, 2.3(f)-(h), and 4.2). **FULFILLED.**`
3. **`plugins/soleur/test/segment-b-positioning-guard.test.ts`:**
   - Delete `const LEGAL_PREFIX = "legal/";` and its exemption comment.
   - In `scanHtmlPage`: change `const claims = !marked && !rel.startsWith(LEGAL_PREFIX);` -> `const claims = !marked;`.
   - In `classify`: delete `if (rel.startsWith(LEGAL_PREFIX)) return ...;` so `/legal/*` returns `{ rel, kind: "scanned", reason: "html" }`.
   - Update unit tests:
     - `totality` test: assert `classify("legal/terms/index.html")` equals `{ rel: "legal/terms/index.html", kind: "scanned", reason: "html" }` (no `#14087` exemption).
     - Replace `"legal pages skip the claim rules but keep the price and JSON-LD rules"` with `"legal pages enforce the CaaS, banned-claim, price, and JSON-LD rules like every other non-vision page"` asserting RED on `caas-as-current-offer`, `secures`, `compliance-claim`, `retired-tier-price`, and `jsonld-priced-offer`, plus a must-PASS synthetic legal page with Segment B wording.

### Ruling L4 — CLO Condition 7 of #14091 (`homepage-waitlist` & `pricing-waitlist` Retirement Disclosure)
Apply identically to canonical + Eleventy mirror (`docs/legal/*` & `plugins/soleur/docs/pages/legal/*`) and append-only to `knowledge-base/legal/*`:

1. **`privacy-policy.md` §4.6 Purpose (canon L195) & Retention (canon L199), §5.3 (canon L433), and §7 Data Retention (canon L626 / mirror L635):**
   - §4.6 Purpose: `...sending beta updates or availability notices under the matching tag (\`beta-updates\`, \`beta-applicant\`, or \`regulated-waitlist\`, and historically the legacy waitlist tags \`pricing-waitlist\` and \`homepage-waitlist\`, both retired and scheduled to be purged by 15 January 2027). On the \`/api/apply\` route, Jikigai transmits only your email address and tag to Buttondown and does not forward your IP address.`
   - §4.6 Retention: append `Legacy waitlist tags (\`pricing-waitlist\` and \`homepage-waitlist\`) are retired and subscribers on those tags who have not unsubscribed earlier are scheduled to be purged by 15 January 2027 (unless they separately opt into an active list).`
   - §5.3 Buttondown: `We use **Buttondown** ([buttondown.com](https://buttondown.com)) to manage newsletter and optional waitlist/beta-update subscriptions (\`beta-updates\`, \`beta-applicant\`, \`regulated-waitlist\`, plus legacy waitlist tags \`pricing-waitlist\` and \`homepage-waitlist\`, both retired and scheduled to be purged by 15 January 2027) and deliver those emails. ...`
   - §7 Data Retention (`- **Newsletter subscription data:**`, verified 0-drift canon↔mirror): append `Legacy waitlist tags (\`pricing-waitlist\` and \`homepage-waitlist\`) are retired and subscribers on those tags who have not unsubscribed earlier are scheduled to be purged by 15 January 2027 (unless they separately opt into an active list).`
2. **`gdpr-policy.md` §3.6 (canon L164), §8.3 Newsletter Subscriber Data (canon L697 / mirror L695), & §10 item 6 (canon L769):**
   - §3.6: update tag parenthetical to `(\`beta-updates\`, \`beta-applicant\`, \`regulated-waitlist\`, plus legacy waitlist tags \`pricing-waitlist\` and \`homepage-waitlist\`, both retired and scheduled to be purged by 15 January 2027)` and append `; subscribers remaining on the retired \`pricing-waitlist\` and \`homepage-waitlist\` tags are scheduled to be purged by 15 January 2027 (unless they separately opt into an active list).` to the final withdrawal sentence.
   - §8.3 Newsletter Subscriber Data (verified 0-drift canon↔mirror): append `Legacy waitlist tags (\`pricing-waitlist\` and \`homepage-waitlist\`) are retired and subscribers on those tags who have not unsubscribed earlier are scheduled to be purged by 15 January 2027 (unless they separately opt into an active list).`
   - §10 item 6: update tag list to `active tags \`beta-updates\`, \`beta-applicant\`, \`regulated-waitlist\`; legacy waitlist tags \`pricing-waitlist\` and \`homepage-waitlist\`, both retired and scheduled to be purged by 15 January 2027` and update Email retention to `until the subscriber unsubscribes (and for the retired \`pricing-waitlist\` and \`homepage-waitlist\` tags, scheduled to be purged by 15 January 2027 unless the subscriber separately opts into an active list).`
3. **`data-protection-disclosure.md` §2.3(e) (canon L204 / mirror L213) & §4.2 Buttondown row (canon L314 / mirror L323):**
   - §2.3(e) Newsletter subscription management (verified 0-drift canon↔mirror): append `Legacy waitlist tags (\`pricing-waitlist\` and \`homepage-waitlist\`) are retired and subscribers on those tags who have not unsubscribed earlier are scheduled to be purged by 15 January 2027 (unless they separately opt into an active list).`
   - §4.2 Buttondown row (keep cols 1, 3, 4, 5 verbatim; update col 2 Processing Activity cell only): `Newsletter and optional waitlist/beta-update subscription management and email delivery (\`beta-updates\`, \`beta-applicant\`, \`regulated-waitlist\`; legacy waitlist tags \`pricing-waitlist\` and \`homepage-waitlist\` retired and scheduled to be purged by 15 January 2027)`
4. **`knowledge-base/legal/article-30-register.md` (APPEND-ONLY; preserve existing text verbatim):**
   - PA-6 `(b) Purposes` (L163): append `**[Amended 2026-12-13 (#14091 Conditions 6–7 / #14087, conditioned on merge of PR #14128): records the previously omitted legacy \`homepage-waitlist\` Buttondown tag alongside \`pricing-waitlist\`. Both \`pricing-waitlist\` and \`homepage-waitlist\` are retired as of Wave 2b and scheduled to be purged by 15 January 2027 following the single Segment B repositioning update notice (#14091); active double opt-in tags remain \`beta-updates\`, \`beta-applicant\`, and \`regulated-waitlist\`.]**`
   - PA-6 `Collection surfaces` (L165): append `**[Amended 2026-12-13 (#14091 Condition 7 / #14087, conditioned on merge of PR #14128): records the previously omitted legacy homepage waitlist signup surface (\`homepage-waitlist\`, retired in Wave 2b alongside \`pricing-waitlist\`).]**`
   - PA-6 `(f) Retention` (L171): append `**[Amended 2026-12-13 (#14091 Conditions 6–7 / #14087, conditioned on merge of PR #14128): legacy waitlist tags \`pricing-waitlist\` and \`homepage-waitlist\` are retired and scheduled for permanent deletion by 15 January 2027 (unless a subscriber unsubscribes earlier or separately opts into an active list); operator to record actual purge execution date upon completion.]**`
   - Vendor / Sub-Processor Mapping — Buttondown row (L477): append to Notes cell `**[Amended 2026-12-13 (#14091 Conditions 6–7 / #14087, conditioned on merge of PR #14128): adds previously omitted legacy tag \`homepage-waitlist\`; both \`pricing-waitlist\` and \`homepage-waitlist\` are retired and scheduled to be purged by 15 January 2027.]**`
5. **`knowledge-base/legal/compliance-posture.md`:**
   - Top-of-file dated HTML comment recording PR #14128 (conditioned on merge, void if unmerged) + update frontmatter `last_updated: 2026-12-13`.
   - `## Legal Documents` table (L135–151): update `Terms & Conditions` row to `| Terms & Conditions | \`docs/legal/terms-and-conditions.md\` | 2.6.2 | 2026-12-13 | Active |` (bare semver required by `check-tc-document-sha.sh`), and update `Last Updated` to `2026-12-13` for `Privacy Policy`, `Article 30 Register (RoPA)`, `Cookie Policy`, `GDPR Policy`, `Acceptable Use Policy`, `Data Protection Disclosure`, and `Disclaimer`.
   - `## Vendor DPA Status` — `Buttondown LLC` row (L175): keep columns 1–5 intact (`Buttondown LLC | AUTO | 2026-03-18 (verified 2026-12-12, #13980) | EU SCCs Module 2 ONLY (Decision (EU) 2021/914) — NOT EU-US DPF | US-based (all 12 Buttondown subprocessors US-based)`) and append pipe-free text to Notes cell: `**[Amended 2026-12-13 (#14091 Conditions 6–7 / #14087, conditioned on merge of PR #14128): adds previously omitted legacy waitlist tag \`homepage-waitlist\`; both \`pricing-waitlist\` and \`homepage-waitlist\` are retired and scheduled to be purged by 15 January 2027 (unless subscribers unsubscribe earlier or affirmatively opt into an active list). Active tags remain \`beta-updates\`, \`beta-applicant\`, and \`regulated-waitlist\`.]**`

### Ruling L5 — CLO Counsel-Review Audit (`knowledge-base/legal/audits/2026-12-counsel-review-14087.md`)
- Create `knowledge-base/legal/audits/2026-12-counsel-review-14087.md` modeled on `2026-12-counsel-review-13310.md` and `2026-12-counsel-review-13311.md` (with YAML frontmatter: `title`, `type: counsel-review`, `date: 2026-12-13`, `issue: 14087`, `related_issues: [13980, 14091]`, `pr: 14128`, `status`, `signed_off_at: 2026-12-13`, `signed_off_by`, `disposition`, `non_blocking`, `re_evaluation_triggers`).
- **Conditioned on merge of PR #14128 (void if unmerged)** + mandatory draft-not-legal-advice disclaimer.
- **Data-flow & artifact table verified against code/files:** every cited symbol (`TC_VERSION`, `TC_DOCUMENT_SHA`, `TC_BUMP_METADATA`, `LEGAL_DOC_SHAS`, `scanHtmlPage`, `classify`, `BODY_EQUIVALENCE_DOCS`) verified via `git grep`, no line numbers cited.
- **No-breach wording (`lint-legal-registers.sh` compatibility):** Record plainly that the prior omission of `homepage-waitlist` was a transparency and record-keeping gap (no personal-data breach and no supervisory-authority notification warranted; processing rested on double opt-in consent via Buttondown under EU SCCs Module 2), **without** using the breach-determination tokens (`4(12)`, `33(5)`, `Art. 33`, `Article 33`, `Article 4(12)`) that trigger `scripts/lint-legal-registers.sh`'s `DETERMINATION_PATTERN` breach-register cross-check.
- **External-counsel re-evaluation triggers:** (1) Wave 3 Paid Partner #2+ / first arms-length commercial Web Platform account; (2) on or before 15 January 2027 verification of legacy waitlist tag purge (#14091 Condition 6) and append of actual purge execution date; (3) any attempt to re-exempt `legal/*` from Guard 1; (4) any change to Buttondown DPA, sub-processors, or EU SCCs Module 2 transfer posture.

### Ruling L6 — Paraphrase-Only `**Last Updated:**` Prepends (Zero Guard 1 Self-Match)
Prepend identically to canonical and Eleventy mirror (preserving the single `**Last Updated:**` line and full `Previous:` chain; updating mirror hero `<p>Effective February 20, 2026 | Last Updated December 13, 2026</p>` on all 7 docs; NEVER quoting `"Company-as-a-Service"`, `"CaaS"`, `"GDPR-compliant"`, `"secures"`, or PR numbers):

- **`terms-and-conditions.md`:** `**Last Updated:** December 13, 2026 *(Updated the subtitle and Section 1 product description to align with the AI Engineering Department offer led by a persistent AI CTO for SaaS founders, replacing prior multi-department platform wording while preserving the harness-neutral Plugin definition. **Tier 2 clarifying change (\`TC_VERSION\` 2.6.1 → 2.6.2); creates no new obligation, restriction, processing purpose, sub-processor, recipient, or international transfer.**)* Previous: October 19, 2026 ...`
- **`privacy-policy.md`:** `**Last Updated:** December 13, 2026 *(Updated Section 1 product wording to align with the AI Engineering Department offer led by a persistent AI CTO for SaaS founders (replacing prior multi-department platform wording while preserving the harness-neutral Plugin definition), and updated Sections 4.6, 5.3, and 7 to disclose the previously omitted legacy \`homepage-waitlist\` Buttondown tag alongside \`pricing-waitlist\`, recording that both legacy waitlist tags are retired and scheduled to be purged by 15 January 2027. **No new sub-processor or international transfer is introduced; paired Terms & Conditions clarifying update moves \`TC_VERSION\` to 2.6.2.**)* Previous: December 12, 2026 ...`
- **`gdpr-policy.md`:** `**Last Updated:** December 13, 2026 *(Updated the subtitle, Section 1 product wording, and Section 12 professional-audience wording to align with the AI Engineering Department offer for SaaS founders, small teams, and technical builders (replacing prior multi-department platform wording while preserving the harness-neutral Plugin definition), and updated Sections 3.6, 8.3, and 10 item 6 to disclose the previously omitted legacy \`homepage-waitlist\` Buttondown tag alongside \`pricing-waitlist\`, recording that both legacy waitlist tags are retired and scheduled to be purged by 15 January 2027. **No new sub-processor or international transfer is introduced; paired Terms & Conditions clarifying update moves \`TC_VERSION\` to 2.6.2.**)* Previous: December 12, 2026 ...`
- **`data-protection-disclosure.md`:** `**Last Updated:** December 13, 2026 *(Updated Sections 2.3(e) and 4.2 to disclose the previously omitted legacy \`homepage-waitlist\` Buttondown tag alongside \`pricing-waitlist\`, recording that both legacy waitlist tags are retired and scheduled to be purged by 15 January 2027, and tightened Section 8.1(a) wording to refer accurately to GDPR Article 28 data processing terms without an overbroad statutory-compliance adjective. **No new sub-processor or international transfer is introduced; paired Terms & Conditions clarifying update moves \`TC_VERSION\` to 2.6.2.**)* Previous: December 12, 2026 ...`
- **`acceptable-use-policy.md`:** `**Last Updated:** December 13, 2026 *(Updated the subtitle to align with the AI Engineering Department offer, replacing prior multi-department platform wording. **Clarifying label update only; adds no use restriction and does not change your responsibilities under this Policy.**)* Previous: October 26, 2026 ...`
- **`disclaimer.md`:** `**Last Updated:** December 13, 2026 *(Updated the subtitle and opening scope sentence to align with the AI Engineering Department offer led by a persistent AI CTO for SaaS founders across the Web Platform and harness-neutral Plugin, replacing prior multi-department platform wording. **Clarifying product-description update only; no change to warranty disclaimers or liability caps.**)* Previous: September 13, 2026 ...`
- **`cookie-policy.md`** (`NO_BODY_LAST_UPDATED`): Canonical L12 & mirror L21 `**Last updated:** December 13, 2026` (lowercase `u` preserved); mirror hero `<p>Effective February 20, 2026 | Last Updated December 13, 2026</p>`.

## Implementation Phases

### Phase 1: RED Tests — Remove `LEGAL_PREFIX` Exemption in Guard 1
- Update `plugins/soleur/test/segment-b-positioning-guard.test.ts` to:
  1. Remove `LEGAL_PREFIX` from `scanHtmlPage` (`const claims = !marked;`) and `classify` (remove the `#14087` legal exemption branch).
  2. Update the `totality` test assertion (`classify("legal/terms/index.html")` returns `{ rel: "legal/terms/index.html", kind: "scanned", reason: "html" }`).
  3. Invert the legal-pages unit test to assert RED on `caas-as-current-offer`, `secures`, `compliance-claim`, `retired-tier-price`, and `jsonld-priced-offer` inside `legal/*` HTML pages (including in `**Last Updated:**` prose), plus PASS on a Segment B legal page carrying the site-wide `"Company-as-a-Service (vision)"` footer link.
  4. Add a `withTempDir` + `scanSite` two-page second-member test (Guard Contract Mutation #4: clean `legal/privacy-policy/index.html` + violating `legal/disclaimer/index.html` -> RED on the second page).
  5. Assert in the live-site identity test (`SCAN.scanned`) that `legal/index.html` and all 9 `legal/<slug>/index.html` pages are scanned (non-vacuous coverage).
- Run `bun test plugins/soleur/test/segment-b-positioning-guard.test.ts` (with fresh Eleventy build) and confirm RED on the exact pre-edit legal corpus hits (6 CaaS docs + Cookie Policy `secures` + DPD `GDPR-compliant`).

### Phase 2: Canonical Legal Corpus + Eleventy Mirrors (Lockstep)
- Apply CLO Rulings L2, L3, L4 (including the 3 sibling retention bullets: Privacy Policy §7, GDPR Policy §8.3, DPD §2.3(e)), and L6 identically to all 7 canonical docs in `docs/legal/` and their 7 paired mirrors in `plugins/soleur/docs/pages/legal/` (`terms-and-conditions`, `privacy-policy`, `gdpr-policy`, `data-protection-disclosure`, `cookie-policy`, `acceptable-use-policy`, `disclaimer`), updating all 7 mirror `<section class="page-hero">` `<p>` date lines to `Last Updated December 13, 2026` (and keeping `cookie-policy.md` body lowercase `**Last updated:** December 13, 2026`, `individual-cla` and `corporate-cla` untouched). Complete all body + `**Last Updated:**` + hero edits before Phase 3 SHA computation.
- Verify no relative `.md` links were introduced in any mirror and no `published-retention.test.ts`, `seo-config-rules.test.ts`, or `lint-encryption-posture.py` anchors were disturbed.

### Phase 3: `TC_VERSION` Bump (`2.6.1` -> `2.6.2`), SHA Repinning, and Parity Replicas
- Compute `sha256sum docs/legal/*.md` for all 7 edited canonical docs.
- Update `apps/web-platform/lib/legal/tc-version.ts`: bump `TC_VERSION` to `"2.6.2"` (single-line declaration), repin `TC_DOCUMENT_SHA` (single 64-hex literal in declaration block for `seed-live-verify-user.sh` sed parser), and update `TC_BUMP_METADATA` per Ruling L1.
- Update `apps/web-platform/lib/legal/legal-doc-shas.ts`: repin SHAs for `acceptable-use-policy`, `cookie-policy`, `data-protection-disclosure`, `disclaimer`, `gdpr-policy`, and `privacy-policy`.
- Update `apps/web-platform/scripts/seed-dev-users.sh` and `apps/web-platform/scripts/seed-qa-user.sh` to `TC_VERSION="2.6.2"`.

### Phase 4: Internal Legal Registers & CLO Counsel-Review Audit
- Append Ruling L4 amendments (conditioned on merge of PR #14128) to `knowledge-base/legal/article-30-register.md` (PA-6 `(b)`, `Collection surfaces`, `(f)`, and Vendor Mapping Buttondown row).
- Update `knowledge-base/legal/compliance-posture.md`: prepend PR #14128 merge-conditioned HTML comment, update frontmatter `last_updated: 2026-12-13`, update `## Legal Documents` table (`Terms & Conditions` `2.6.2` / `2026-12-13` + 7 sibling doc dates), and append pipe-free Ruling L4 amendment to `Buttondown LLC` Notes cell (keeping columns 1–5 verbatim).
- Author `knowledge-base/legal/audits/2026-12-counsel-review-14087.md` per Ruling L5 (`lint-legal-registers.sh`-clean — zero `4(12)` / `33(5)` / `Art. 33` / `Article 33` / `Article 4(12)` tokens in frontmatter or body, code-verified symbol anchors, no line numbers).

### Phase 5: Full Legal, Positioning, and Compliance Verification
- Run all 5 `docs/legal/**` CI gates, `bash scripts/lint-legal-registers.sh`, `python3 scripts/lint-encryption-posture.py`, `bash scripts/probe-legal-corpus-truth.sh`, Vitest legal suites (`npm --prefix apps/web-platform run test:ci -- test/legal-doc-consistency.test.ts test/legal-doc-shas-guard.test.ts test/accept-terms-copy-regression.test.tsx test/tc-version.test.ts test/legal-acceptance/published-retention.test.ts test/seo-config-rules.test.ts`), fresh Eleventy build + `bun test plugins/soleur/test/segment-b-positioning-guard.test.ts`, and `soleur:gdpr-gate` work-exit check.
- Ensure PR #14128 body explicitly documents the Tier 2 T&C classification (`2.6.1` -> `2.6.2`) + Tier 1/Tier 2 non-T&C classifications and reasoning per `knowledge-base/legal/tc-version-bump-policy.md` (and cites #14130 for the deferred `legal.njk` card-copy update).

## Files to Edit

- `docs/legal/terms-and-conditions.md`
- `plugins/soleur/docs/pages/legal/terms-and-conditions.md`
- `docs/legal/privacy-policy.md`
- `plugins/soleur/docs/pages/legal/privacy-policy.md`
- `docs/legal/gdpr-policy.md`
- `plugins/soleur/docs/pages/legal/gdpr-policy.md`
- `docs/legal/data-protection-disclosure.md`
- `plugins/soleur/docs/pages/legal/data-protection-disclosure.md`
- `docs/legal/cookie-policy.md`
- `plugins/soleur/docs/pages/legal/cookie-policy.md`
- `docs/legal/acceptable-use-policy.md`
- `plugins/soleur/docs/pages/legal/acceptable-use-policy.md`
- `docs/legal/disclaimer.md`
- `plugins/soleur/docs/pages/legal/disclaimer.md`
- `apps/web-platform/lib/legal/tc-version.ts`
- `apps/web-platform/lib/legal/legal-doc-shas.ts`
- `apps/web-platform/scripts/seed-dev-users.sh`
- `apps/web-platform/scripts/seed-qa-user.sh`
- `knowledge-base/legal/article-30-register.md`
- `knowledge-base/legal/compliance-posture.md`
- `plugins/soleur/test/segment-b-positioning-guard.test.ts`

## Files to Create

- `knowledge-base/legal/audits/2026-12-counsel-review-14087.md`

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - Authenticated Web Platform users hit an `/accept-terms` redirect loop or record a mismatched `document_sha` in the WORM `public.tc_acceptances` ledger if `TC_VERSION`, `TC_DOCUMENT_SHA`, or seed scripts diverge;
  - Founders evaluating Soleur on `/legal/*` see contradictory "Company-as-a-Service" positioning or an incomplete waitlist privacy disclosure lacking `homepage-waitlist` and the 15 January 2027 purge date.
- **If this leaks, the user's legal consent / compliance trust is exposed via:**
  - Published `/legal/*` pages diverging from canonical `docs/legal/*.md` or making unsubstantiated compliance claims (`GDPR-compliant`, `secures`), or `public.tc_acceptances` recording a stale SHA under `TC_VERSION` `2.6.2` — creating GDPR Art. 5(2) / Art. 13 demonstrability exposure and eroding founder trust.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Editing `apps/web-platform/lib/legal/tc-version.ts` and `legal-doc-shas.ts` (both inside the sensitive `apps/web-platform/lib/legal/` surface) directly governs every user's WORM Terms acceptance record and mandatory middleware re-acceptance gate, so a single broken pin or misleading legal disclosure is a user-visible legal/trust incident.
- **Review-time requirement:** `soleur:engineering:review:user-impact-reviewer` will be invoked at review time, and `requires_cpo_signoff: true` is enforced at plan time.

## Observability

```yaml
liveness_signal:
  what: "CI legal SHA/version/mirror/scope/positioning guard suite and /accept-terms TC_VERSION middleware gate"
  cadence: "per-PR and per-merge-group push (CI); per-request on app.soleur.ai"
  alert_target: "GitHub Actions required status checks (tc-document-sha-guard, test) and Sentry web-platform alerts"
  configured_in: ".github/workflows/ci.yml"

error_reporting:
  destination: "GitHub Actions check annotations (::error::) for CI legal gates; Sentry web-platform via SENTRY_DSN for /api/accept-terms runtime errors"
  fail_loud: "Non-zero exit with ::error:: file/line diagnostics on SHA/TC_VERSION/seed/compliance-posture/mirror/scope/Guard-1 drift; HTTP 4xx/5xx + Sentry capture on /api/accept-terms failure"

failure_modes:
  - mode: "Canonical legal doc edited without paired LEGAL_DOC_SHAS or TC_DOCUMENT_SHA refresh"
    detection: "apps/web-platform/scripts/check-tc-document-sha.sh exits 1 with literal stale diagnostic"
    alert_route: "PR CI required check tc-document-sha-guard blocks merge"
  - mode: "TC_VERSION bumped in tc-version.ts without updating seed-dev-users.sh, seed-qa-user.sh, or compliance-posture.md"
    detection: "check-tc-document-sha.sh Step 2.5 / compliance-posture check exits 1 with drift diagnostic"
    alert_route: "PR CI required check tc-document-sha-guard blocks merge"
  - mode: "Canonical vs Eleventy mirror body drift grows, reorders, or introduces relative .md links"
    detection: "scripts/lint-legal-mirror-drift-baseline.sh exits 1 with GREW/REORDERED/CONTENT CHANGED/PUBLISHED LINK 404s"
    alert_route: "PR CI required check blocks merge"
  - mode: "CaaS-as-current-offer or banned claim reappears on any built /legal/* HTML page"
    detection: "plugins/soleur/test/segment-b-positioning-guard.test.ts fails with [caas-as-current-offer] or [BANNED] violation"
    alert_route: "PR CI required check test blocks merge"

logs:
  where: "GitHub Actions workflow logs for CI legal gates; Better Stack EU Logs (source 2457081) for web-platform /api/accept-terms"
  retention: "GitHub Actions 90 days; Better Stack 90 days"

discoverability_test:
  command: "bash scripts/probe-legal-corpus-truth.sh"
  expected_output: "CORPUS-OK"
```

## Guard Contract

### Guard 1 — Segment B Positioning Guard Over Published Legal Pages

**Property.** Every built HTML page under `/legal/` published by the Eleventy docs build enforces the exact same CaaS-as-current-offer, banned-claim, Soleur-price, JSON-LD, and CSP rules as every other non-vision page, with zero `LEGAL_PREFIX` claim exemption.

**Assembly.** The chokepoint is the Eleventy build output directory walked by `scanSite(site)` in `plugins/soleur/test/segment-b-positioning-guard.test.ts`, where every built file flows through `classify(rel, symlink)` -> `scanHtmlPage(page, rel, datedRecord)` -> `scanSentences(fresh, rel, { claims, caasAny, strictMoney })`. Removing `LEGAL_PREFIX` ensures `claims = !marked` is `true` for every `legal/**/*.html` page (including `legal/index.html` and all 9 `legal/<slug>/index.html` mirrors), covering visible text (body prose, subtitles, `**Last Updated:**` amendment notes, `<noscript>`), crawler-read attributes (`<title>`, `<meta description>`, `og:*`, `alt`, `aria-label`), and JSON-LD strings.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Inject `"Soleur -- Company-as-a-Service Platform"` into a built `legal/terms-and-conditions/index.html` page (either body or `**Last Updated:**` note) | RED (`caas-as-current-offer`) |
| 2 | Inject a banned claim (`"The cookie secures this exchange."` or `"Article 28 GDPR-compliant terms"`) into a built `legal/cookie-policy/index.html` or `legal/data-protection-disclosure/index.html` page | RED (`secures` / `compliance-claim`) |
| 3 | Empty build directory passed to `scanSite(emptyDir)` (guard dispatch vacuity check) | RED (`scanned.length === 0`, required-page identity check fails) |
| 4 | Add a compliant first `legal/privacy-policy/index.html` followed by a second `legal/disclaimer/index.html` containing `"Soleur is a Company-as-a-Service platform"` (second-member check) | RED (`caas-as-current-offer` on second legal page) |
| 5 | Re-introduce a `LEGAL_PREFIX` skip in `scanHtmlPage` while keeping the harness tests intact (suite harness check) | RED (inverted unit test `"legal pages enforce the CaaS, banned-claim, price, and JSON-LD rules..."` fails) |
| 6 | Must-PASS synthetic non-canonical legal HTML page containing Segment B positioning (`"Soleur -- AI Engineering Department"`) and the site-wide footer link `"Company-as-a-Service (vision)"` | PASS (0 violations) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief] add `homepage-waitlist` (with a \"retired; purged by 15 January 2027\" note) to: Privacy Policy §4.6 and §5.3 (`docs/legal/privacy-policy.md` + `plugins/soleur/docs/pages/legal/privacy-policy.md`)" | Ruling L4 items 1–2 / Phase 2 / `docs/legal/privacy-policy.md` + mirror | mapped |
| 2 | "[brief] GDPR Policy (lawful basis + Art. 30 PA-6 — `docs/legal/gdpr-policy.md` + `plugins/soleur/docs/pages/legal/gdpr-policy.md` + `knowledge-base/legal/article-30-register.md`)" | Ruling L4 items 3 & 5 / Phase 2 & 4 / `gdpr-policy.md` + mirror + `article-30-register.md` | mapped |
| 3 | "[brief] Data Protection Disclosure Buttondown row (`docs/legal/data-protection-disclosure.md` + `plugins/soleur/docs/pages/legal/data-protection-disclosure.md`)" | Ruling L4 item 4 / Phase 2 / `data-protection-disclosure.md` + mirror | mapped |
| 4 | "[brief] `knowledge-base/legal/compliance-posture.md` Buttondown row" | Ruling L4 item 6 / Phase 4 / `compliance-posture.md` | mapped |
| 5 | "[brief + #14087] Realign the product description in `docs/legal/**` and `plugins/soleur/docs/pages/legal/**` away from \"Company-as-a-Service\" as the current product to Segment B positioning (\"AI Engineering Department led by a persistent AI CTO for SaaS founders\", framing Company-as-a-Service only as Phase 2+ vision if needed)" | Ruling L2 & L6 / Phase 2 / 6 canonical legal docs + 6 Eleventy mirrors | mapped |
| 6 | "[brief + #14087] obtain CLO review (including `TC_VERSION` bump tier classification per `knowledge-base/legal/tc-version-bump-policy.md`, SHA repinning in `apps/web-platform/lib/legal/legal-doc-shas.ts` and `tc-version.ts`, and CLO counsel-review audit in `knowledge-base/legal/audits/`)" | Rulings L1 & L5 / Phase 3 & 4 / `tc-version.ts`, `legal-doc-shas.ts`, `2026-12-counsel-review-14087.md` | mapped |
| 7 | "[brief + #14087] remove (or document a narrow CLO-approved) `LEGAL_PREFIX` claim exemption in Guard 1 (`plugins/soleur/test/segment-b-positioning-guard.test.ts`)" | Ruling L3 / Phase 1 & 2 / `segment-b-positioning-guard.test.ts` + Cookie Policy §3.3 & DPD §8.1(a) precision edits | mapped |
| 8 | "[brief] Ensure compliance with all five `docs/legal/**` CI gates (`lint-legal-scope-block-placement.sh`, `lint-legal-mirror-drift-baseline.sh`, `check-tc-document-sha.sh`, `legal-doc-consistency.test.ts`, `segment-b-positioning-guard.test.ts`), `soleur:gdpr-gate`, and `soleur:legal:clo`" | Phase 5 verification + Plan Phase 2.7 `soleur:gdpr-gate` + CLO Rulings L1–L6 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `docs/legal/privacy-policy.md` + mirror | Asks 1, 5 ("add `homepage-waitlist` ... to: Privacy Policy §4.6 and §5.3", "Realign the product description in `docs/legal/**` and `plugins/soleur/docs/pages/legal/**`") | asked |
| `docs/legal/gdpr-policy.md` + mirror | Asks 2, 5 ("GDPR Policy (lawful basis + Art. 30 PA-6)", "Realign the product description in `docs/legal/**`") | asked |
| `docs/legal/data-protection-disclosure.md` + mirror | Asks 3, 7 ("Data Protection Disclosure Buttondown row", "remove ... `LEGAL_PREFIX` claim exemption in Guard 1" — requires fixing §8.1(a) `"GDPR-compliant"` collision) | asked |
| `docs/legal/terms-and-conditions.md` + mirror | Ask 5 ("Realign the product description in `docs/legal/**` and `plugins/soleur/docs/pages/legal/**`") | asked |
| `docs/legal/cookie-policy.md` + mirror | Asks 5, 7 ("Realign the product description in `docs/legal/**`", "remove ... `LEGAL_PREFIX` claim exemption in Guard 1" — requires fixing §3.3 `"secures"` collision) | asked |
| `docs/legal/acceptable-use-policy.md` + mirror | Ask 5 ("Realign the product description in `docs/legal/**` and `plugins/soleur/docs/pages/legal/**`") | asked |
| `docs/legal/disclaimer.md` + mirror | Ask 5 ("Realign the product description in `docs/legal/**` and `plugins/soleur/docs/pages/legal/**`") | asked |
| `apps/web-platform/lib/legal/tc-version.ts` | Ask 6 ("`TC_VERSION` bump tier classification ... SHA repinning in ... `tc-version.ts`") | asked |
| `apps/web-platform/lib/legal/legal-doc-shas.ts` | Ask 6 ("SHA repinning in `apps/web-platform/lib/legal/legal-doc-shas.ts`") | asked |
| `apps/web-platform/scripts/seed-dev-users.sh` | — | inferred — justification: mandatory Step 2.5 parity check in `apps/web-platform/scripts/check-tc-document-sha.sh` fails CI if `TC_VERSION` bumps from `2.6.1` to `2.6.2` without updating the hardcoded `TC_VERSION` literal in `seed-dev-users.sh` |
| `apps/web-platform/scripts/seed-qa-user.sh` | — | inferred — justification: mandatory Step 2.5 parity check in `apps/web-platform/scripts/check-tc-document-sha.sh` fails CI if `TC_VERSION` bumps from `2.6.1` to `2.6.2` without updating the hardcoded `TC_VERSION` literal in `seed-qa-user.sh` |
| `knowledge-base/legal/article-30-register.md` | Ask 2 ("Art. 30 PA-6 — ... `knowledge-base/legal/article-30-register.md`") | asked |
| `knowledge-base/legal/compliance-posture.md` | Asks 4, 6, 8 ("`knowledge-base/legal/compliance-posture.md` Buttondown row", "`check-tc-document-sha.sh`" — which also asserts the `Terms & Conditions` row Version cell equals `TC_VERSION`) | asked |
| `knowledge-base/legal/audits/2026-12-counsel-review-14087.md` | Ask 6 ("CLO counsel-review audit in `knowledge-base/legal/audits/`") | asked |
| `plugins/soleur/test/segment-b-positioning-guard.test.ts` | Ask 7 ("remove (or document a narrow CLO-approved) `LEGAL_PREFIX` claim exemption in Guard 1 (`plugins/soleur/test/segment-b-positioning-guard.test.ts`)") | asked |

### Split Assessment

- Subsystems touched: 4 — `docs`, `plugins/soleur`, `apps/web-platform`, `knowledge-base`
- Planned files: 22 | Estimated changed lines: 320
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — although 4 subsystem roots are touched (`>= 4` advisory threshold), all 4 are mechanically coupled by required CI gates (`check-tc-document-sha.sh`, `lint-legal-mirror-drift-baseline.sh`, `legal-doc-consistency.test.ts`, and `segment-b-positioning-guard.test.ts`), and the brief explicitly mandates landing #14087 and CLO condition 7 of #14091 in one atomic PR; splitting across PRs would break required checks mid-flight.

## Acceptance Criteria

### Functional Requirements

- [ ] **AC-1 (Zero CaaS-as-current-offer in legal corpus):** `grep -rniE 'company[\s\x{2010}\x{2011}\x{2013}-]as[\s\x{2010}\x{2011}\x{2013}-]a[\s\x{2010}\x{2011}\x{2013}-]service|\bCaaS\b' docs/legal/ plugins/soleur/docs/pages/legal/` (or `rg -ni 'company[\s\u2010\u2011\u2013-]as[\s\u2010\u2011\u2013-]a[\s\u2010\u2011\u2013-]service|\bCaaS\b' docs/legal/ plugins/soleur/docs/pages/legal/`) returns 0 matches.
- [ ] **AC-2 (Segment B product descriptions + harness-neutral pin):** All 6 realigned legal docs (`terms-and-conditions`, `privacy-policy`, `gdpr-policy`, `cookie-policy`, `acceptable-use-policy`, `disclaimer` — canonical + Eleventy mirror) carry CLO Ruling L2 Segment B wording AND retain the exact `supported AI coding CLIs (including Claude Code, Grok Build, Codex, and Devin CLI)` string pinned by `legal-doc-consistency.test.ts`; all 7 mirror hero `<p>` date lines show `Last Updated December 13, 2026` (and `cookie-policy.md` keeps lowercase `**Last updated:** December 13, 2026` in both canonical and mirror body).
- [ ] **AC-3 (Non-CaaS Guard 1 collisions fixed):** `cookie-policy.md` §3.3 (canon + mirror) no longer contains `secures`, and `data-protection-disclosure.md` §8.1(a) (canon + mirror) no longer contains `GDPR-compliant`, using CLO Ruling L3 wording.
- [ ] **AC-4 (CLO condition 7 of #14091 disclosed everywhere, including sibling retention sections):** `homepage-waitlist` (and `pricing-waitlist`) are disclosed with the `"retired and scheduled to be purged by 15 January 2027"` wording per CLO Ruling L4 (deepened) in:
  - `docs/legal/privacy-policy.md` & mirror (§4.6 Purpose + Retention, §5.3, §7 Data Retention)
  - `docs/legal/gdpr-policy.md` & mirror (§3.6, §8.3 Newsletter Subscriber Data, §10 item 6)
  - `docs/legal/data-protection-disclosure.md` & mirror (§2.3(e) Newsletter subscription management, §4.2 Buttondown row)
  - `knowledge-base/legal/article-30-register.md` (PA-6 `(b)`, `Collection surfaces`, `(f)`, and Vendor Mapping Buttondown row — append-only, conditioned on merge of PR #14128)
  - `knowledge-base/legal/compliance-posture.md` (`Buttondown LLC` Notes cell — preserving `Vendor` and `DPA Status` columns verbatim — plus top-of-file dated comment)
- [ ] **AC-5 (`TC_VERSION` Tier 2 PATCH bump & SHA repinning):** `apps/web-platform/lib/legal/tc-version.ts` sets `TC_VERSION = "2.6.2"`, pins the exact `sha256sum docs/legal/terms-and-conditions.md` in `TC_DOCUMENT_SHA`, and updates `TC_BUMP_METADATA` per CLO Ruling L1; `apps/web-platform/lib/legal/legal-doc-shas.ts` repins all 6 edited non-T&C canonical doc SHAs; `seed-dev-users.sh`, `seed-qa-user.sh`, and `compliance-posture.md` (`Terms & Conditions` row) match `"2.6.2"`.
- [ ] **AC-6 (Guard 1 `LEGAL_PREFIX` removed):** `plugins/soleur/test/segment-b-positioning-guard.test.ts` contains zero `LEGAL_PREFIX` references; `scanHtmlPage` sets `claims = !marked`; `classify` returns `{ rel, kind: "scanned", reason: "html" }` for `legal/*`; unit tests assert RED on CaaS and banned claims inside `legal/*` HTML pages and PASS on Segment B legal pages.
- [ ] **AC-7 (CLO counsel-review audit created):** `knowledge-base/legal/audits/2026-12-counsel-review-14087.md` exists with CLO Ruling L5 frontmatter and sections, conditioned on merge of PR #14128 (void if unmerged), code-verified symbol anchors (no line numbers), and passes `scripts/lint-legal-registers.sh` with exit 0.

### Quality & Compliance Gates

- [ ] **AC-8 (All 5 `docs/legal/**` CI gates green):**
  - `bash scripts/lint-legal-scope-block-placement.sh --base origin/main` exits 0 with 0 violations and 0 unexpected `UNCLASSIFIED` lines.
  - `bash scripts/lint-legal-mirror-drift-baseline.sh --base origin/main` exits 0 (drift non-increasing, 0 `CONTENT CHANGED`, 0 relative `.md` links on mirrors).
  - `bash apps/web-platform/scripts/check-tc-document-sha.sh` exits 0 (all 9 SHAs valid, 3 `BODY_EQUIVALENCE_DOCS` at 0 drift, seed scripts + `compliance-posture.md` at `2.6.2`).
  - `npm --prefix apps/web-platform run test:ci -- test/legal-doc-consistency.test.ts test/legal-doc-shas-guard.test.ts test/accept-terms-copy-regression.test.tsx test/tc-version.test.ts test/legal-acceptance/published-retention.test.ts test/seo-config-rules.test.ts` all pass.
  - `bun test plugins/soleur/test/segment-b-positioning-guard.test.ts` (against fresh Eleventy build) passes with 0 violations across all built pages including `legal/index.html` and all 9 `legal/<slug>/index.html` pages.
- [ ] **AC-9 (Register & posture gates green):** `bash scripts/lint-legal-registers.sh`, `python3 scripts/lint-encryption-posture.py`, and `bash scripts/probe-legal-corpus-truth.sh` all exit 0.
- [ ] **AC-10 (Work-exit `soleur:gdpr-gate` & CLO review):** `soleur:gdpr-gate` runs cleanly at work Phase 2 exit (0 Critical findings); `soleur:legal:clo` + `soleur:engineering:review:user-impact-reviewer` review before merge; PR body states Tier 2 T&C + Tier 1/2 non-T&C classifications and cites #14130 for the deferred `legal.njk` card-copy refresh.

## Domain Review

**Domains relevant:** Legal, Marketing, Product

### Legal

**Status:** reviewed
**Assessment:** `soleur:legal:clo` issued binding internal v1 rulings L1–L6 (2026-12-13, draft counsel-review material requiring external review at Wave 3 Paid Partner #2+ / first arms-length account): Tier 2 PATCH bump (`2.6.1` -> `2.6.2`) for T&C; Tier 1 for PP/GDPR/DPD and Tier 2 for Cookie/AUP/Disclaimer; exact approved Segment B product-description prose (L2); rewording of `secures` and `GDPR-compliant` enabling full `LEGAL_PREFIX` removal (L3); exact `homepage-waitlist` + `pricing-waitlist` retired/15-Jan-2027 disclosure wording (L4); audit artifact specification `2026-12-counsel-review-14087.md` (L5); and paraphrase-only `**Last Updated:**` rule to prevent Guard 1 self-match (L6).

### Marketing

**Status:** reviewed
**Assessment:** `soleur:marketing:cmo` approved the Segment B legal realignment and full `LEGAL_PREFIX` removal (Option A). Confirmed legal intros should name both the hosted Web Platform and self-hosted BSL 1.1 Plugin without copying the marketing control line as an unqualified warranty, harmonized `"AI-powered agents"` -> `"AI agents"` in T&C §1, and noted stale card copy in `legal.njk` (descoped here because `legal.njk` has zero Guard 1/CaaS/waitlist hits).

### Product/UX Gate

**Tier:** advisory
**Decision:** auto-accepted (pipeline); CPO sign-off (`requires_cpo_signoff: true`) **APPROVED** (CPO-1 discharged via #14130)
**Agents invoked:** soleur:product:spec-flow-analyzer, soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface — zero `.tsx`/`.jsx`/`.njk`/`.html` files in `## Files to Edit` or `## Files to Create`)

#### Findings
- `soleur:product:cpo` signed off (`APPROVED WITH CONDITIONS`, CPO-1 immediately discharged by creating GitHub issue **#14130** for `plugins/soleur/docs/pages/legal.njk`): confirmed executing `TC_VERSION` `2.6.1` -> `2.6.2` now while `app.soleur.ai` has 0 arms-length accounts is optimal timing, approved `/accept-terms` banner wording (`TC_BUMP_METADATA`), and approved descoping `legal.njk` from PR #14128.
- `soleur:product:spec-flow-analyzer` verified every `TC_VERSION` `2.6.1` -> `2.6.2` ripple surface (`middleware.ts`, `ws-handler.ts`, `accept-terms/page.tsx`, `accept-terms-copy-regression.test.tsx` no-period regex, `seed-dev-users.sh`, `seed-qa-user.sh`, `seed-live-verify-user.sh` single-SHA sed parser, `compliance-posture.md` bare-semver regex), confirmed the 2 non-CaaS Guard 1 collisions, confirmed `NO_BODY_LAST_UPDATED` manual check for `cookie-policy.md`, and confirmed zero `lint-legal-scope-block-placement.sh` triggers on CLO L2/L4 wording.

## Test Scenarios

### Acceptance Tests (RED phase targets)

- **TS-1 (`unit` — Guard 1 `LEGAL_PREFIX` removal RED -> GREEN):** Given `LEGAL_PREFIX` is removed from `plugins/soleur/test/segment-b-positioning-guard.test.ts`, when `bun test plugins/soleur/test/segment-b-positioning-guard.test.ts` runs against the pre-edit Eleventy build, then it fails with `caas-as-current-offer` on the 6 legal pages, `secures` on `legal/cookie-policy/index.html`, and `compliance-claim` on `legal/data-protection-disclosure/index.html`; after Phase 2 edits and rebuild, the same command exits 0 with 0 violations and confirms `SCAN.scanned` includes `legal/index.html` and all 9 `legal/<slug>/index.html` pages.
- **TS-2 (`unit` — Guard 1 synthetic legal-page assertions + second-member Mutation #4):** Given `scanHtmlPage` runs on `legal/terms-and-conditions/index.html` and `legal/cookie-policy/index.html`, when injected with `"Soleur -- Company-as-a-Service Platform"`, `"The cookie secures this exchange."`, `"Article 28 GDPR-compliant terms"`, or `"Plans are $49/month."`, then Guard 1 reports `caas-as-current-offer`, `secures`, `compliance-claim`, and `retired-tier-price` respectively; given a `withTempDir` `scanSite` fixture with a clean `legal/privacy-policy/index.html` and a violating `legal/disclaimer/index.html`, Guard 1 reports `caas-as-current-offer` on the second page; when given Segment B legal text plus the footer `"Company-as-a-Service (vision)"` link, it returns `[]`.
- **TS-3 (`integration` — SHA & `TC_VERSION` parity):** Given Phase 2–4 edits are applied, when `bash apps/web-platform/scripts/check-tc-document-sha.sh` and `npm --prefix apps/web-platform run test:ci -- test/legal-doc-shas-guard.test.ts test/tc-version.test.ts test/accept-terms-copy-regression.test.tsx` run, then all 9 doc SHAs match, all 3 `BODY_EQUIVALENCE_DOCS` have 0 normalized drift, `seed-dev-users.sh` / `seed-qa-user.sh` / `compliance-posture.md` match `TC_VERSION="2.6.2"`, and `TC_BUMP_METADATA.substantiveChange` passes `/^[§A-Z][^.]{9,}$/`.
- **TS-4 (`integration` — Mirror-drift ratchet, scope-block placement, and consistency):** Given Phase 2 edits are applied identically across canonical and mirror, when `bash scripts/lint-legal-mirror-drift-baseline.sh --base origin/main`, `bash scripts/lint-legal-scope-block-placement.sh --base origin/main`, and `npm --prefix apps/web-platform run test:ci -- test/legal-doc-consistency.test.ts test/legal-acceptance/published-retention.test.ts test/seo-config-rules.test.ts` run, then all exit 0 with 0 violations and 0 `.md` links on mirrors.
- **TS-5 (`integration` — Registers, encryption-posture parity, and corpus truth):** Given Phase 4 edits to `article-30-register.md`, `compliance-posture.md`, and `2026-12-counsel-review-14087.md`, when `bash scripts/lint-legal-registers.sh`, `python3 scripts/lint-encryption-posture.py`, and `bash scripts/probe-legal-corpus-truth.sh` run, then all exit 0 and `probe-legal-corpus-truth.sh` prints `CORPUS-OK`.

### Edge Cases

- **TS-6 (`unit` — Cookie Policy manual date parity):** Verify `docs/legal/cookie-policy.md` (`**Last updated:** December 13, 2026`), `plugins/soleur/docs/pages/legal/cookie-policy.md` body (`**Last updated:** December 13, 2026`) and hero (`Last Updated December 13, 2026`), and `compliance-posture.md` (`2026-12-13`) all agree (since `cookie-policy` is in `NO_BODY_LAST_UPDATED`).
- **TS-7 (`unit` — `seed-live-verify-user.sh` parser check):** Verify `sed -n 's/^export const TC_VERSION = "\([^"]*\)";$/\1/p' apps/web-platform/lib/legal/tc-version.ts` prints `2.6.2` and the `TC_DOCUMENT_SHA` block yields exactly 1 64-hex match.
- **TS-8 (`unit` — Paraphrase-only `**Last Updated:**` anti-self-match):** Verify `grep -rniE 'company[ -]as[ -]a[ -]service|\bCaaS\b' docs/legal/ plugins/soleur/docs/pages/legal/` returns 0 hits, proving no `**Last Updated:**` amendment note re-introduced CaaS text.

## Dependencies & Risks

- **Risk 1 (Live user T&C re-acceptance UX):** Bumping `TC_VERSION` `2.6.1` -> `2.6.2` prompts authenticated `app.soleur.ai` users to re-accept on next login (currently 0 arms-length accounts; only owner/alias/team accounts per `compliance-posture.md` 2026-12-09 check). Mitigated by accurate `TC_BUMP_METADATA` explaining zero change to rights/obligations, and updating `seed-dev-users.sh` / `seed-qa-user.sh` in lockstep.
- **Risk 2 (Pre-existing mirror drift collision):** Editing any already-drifting line in `privacy-policy.md`, `gdpr-policy.md`, or `data-protection-disclosure.md` fails `lint-legal-mirror-drift-baseline.sh` with `CONTENT CHANGED`. Verified live that zero target lines (including all 7 `**Last Updated:**` lines) currently drift.
- **Risk 3 (`lint-legal-registers.sh` `DETERMINATION_PATTERN`):** Writing breach-determination tokens (`4(12)`, `33(5)`, `Art. 33`, `Article 33`) in `2026-12-counsel-review-14087.md` would fail `lint-legal-registers.sh`. Mitigated by following the `13310`/`13311` non-breach audit format.
- **Risk 4 (Post-merge #14091 Condition 6 purge):** This PR fulfills Condition 7 (disclosure) only; executing the Buttondown tag purge by 15 January 2027 remains tracked on #14091 (operator go-ahead required before sending draft `em_47ngazb8ap898b9cd71374d361`, then Condition 6 purge within 30 days).

## References & Research

- Related issues: #14087 (Closes), #14091 (Ref — fulfills CLO condition 7), #13980 (Ref)
- Draft PR: #14128
- Precedent audits: `knowledge-base/legal/audits/2026-12-counsel-review-13310.md`, `knowledge-base/legal/audits/2026-12-counsel-review-13311.md`
- Policies & guides: `knowledge-base/legal/tc-version-bump-policy.md`, `knowledge-base/marketing/brand-guide.md`
- Guard & gate authorities: `plugins/soleur/test/segment-b-positioning-guard.test.ts`, `scripts/lint-legal-scope-block-placement.sh`, `scripts/lint-legal-mirror-drift-baseline.sh`, `scripts/lib/legal-normalise.sh`, `apps/web-platform/scripts/check-tc-document-sha.sh`, `apps/web-platform/test/legal-doc-consistency.test.ts`, `scripts/lint-legal-registers.sh`, `scripts/lint-encryption-posture.py`
