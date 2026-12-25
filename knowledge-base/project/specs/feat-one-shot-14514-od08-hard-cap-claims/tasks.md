# Tasks — `#14514` (`OD-08`: Reconcile Public, Outbound, Legal, and In-App "Hard Cap / No Automatic Overage" Claims)

**Plan:** `knowledge-base/project/plans/2026-12-25-chore-reconcile-hard-cap-overage-claims-plan.md`
**Spec:** `knowledge-base/project/specs/feat-one-shot-14514-od08-hard-cap-claims/spec.md`
**Branch:** `feat-one-shot-14514-od08-hard-cap-claims`
**Lane:** `cross-domain` | **Threshold:** `single-user incident` | **Requires CPO sign-off:** `true`

---

## Phase 0 — Pre-Work Operator Confirmation Gate

- [ ] 0.1 Confirm operator-only decisions recorded in `decision-challenges.md` before modifying product/public/legal files:
  - `OD-08-FREEZE` (`operator (scope)` / `operator (legal-risk)`): Option B (keep `terms-and-conditions.md`, `TC_VERSION = "2.6.2"`, `article-30-register.md` frozen for Stage-3 PR D / W32) vs Option A.
  - `OD-08-BRAND-TILE`, `OD-08-BRAND-WENEVER`, `OD-08-BRAND-BANLIST` (`operator (brand)`): CMO Flags B1–B3 (`index.njk` Tile #2 16-word copy, `"We never"` reframing, `brand-guide.md` Banned Claims expansion).
  - `OD-08-PASSTHROUGH` (`operator (scope)`): Remove `"or pass through at cost"` from `vision.md`, `pricing-strategy.md`, and `design-partner-application.pen`.
  - `OD-08-MODEL1-TAIL` (`operator (legal-risk)`): Keep Model 1 commercial tail-absorption rules deferred to Wave 3 MSA/ToS v3 (never claim zero overage publicly now).
- [ ] 0.2 Verify worktree CWD and branch (`cd /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14514-od08-hard-cap-claims && pwd && git branch --show-current`) and confirm `node_modules/` dependencies are installed in the worktree (`npm ci` / `bun install` if absent — never edit lockfiles).

## Phase 1 — Shared SSOT Constant & Live-App `app.soleur.ai` Surfaces (`OD08-W4`)

- [ ] 1.1 Create zero-import `apps/web-platform/lib/leader-loop-constants.ts` exporting `PER_SPAWN_COST_CEILING_CENTS = 260` (with zero-import invariant comment mirroring `lib/failure-reason.ts`) and re-export it from `apps/web-platform/server/inngest/leader-prompts/constants.ts` (CTO T2).
- [ ] 1.2 Update `apps/web-platform/components/dashboard/failure-reason-copy.ts`: interpolate `$${(PER_SPAWN_COST_CEILING_CENTS / 100).toFixed(2)}` in `cost_ceiling_exceeded` and apply CPO §3.4 copy for `byok_cap_exceeded`, `cancelled_by_operator`, `run_paused`, and `cap_check_unavailable`.
- [ ] 1.3 Update `apps/web-platform/lib/legal/disclosures.ts` `RUNTIME_COST_DISCLOSURE` with CLO Item L3.6 verbatim text (preserving `"disclaims warranty for runtime cost"` and keeping `RUNTIME_AI_DISCLOSURE` untouched).
- [ ] 1.4 Update `apps/web-platform/components/settings/api-usage-section.tsx` (header subtitle, `EmptyState`, `WorkflowBreakdown` subtitle, and provenance footnote removing `"Actual spend"`, `"no middle layer"`, `"Nothing is left out"`, and `"match to the cent"`, per CPO §3.1 & CTO T3).
- [ ] 1.5 Update `apps/web-platform/components/settings/delegation-funded-pane.tsx` (subtitle, `spendUnavailable` banner, `Cap Left` → `Est. Limit Left`, footer legend, revoke confirm dialog per CPO §3.2) and sibling `apps/web-platform/components/chat/delegation-banner.tsx` (`"daily cap still applies"` → stop-new-requests wording, CTO T4).
- [ ] 1.6 Update `apps/web-platform/components/scope-grants/scope-grant-row.tsx` footer cost disclosure per CPO §3.3.
- [ ] 1.7 Update `apps/web-platform/components/chat/chat-surface.tsx` and `apps/web-platform/components/chat/workflow-lifecycle-bar.tsx` (`Spend unavailable (not $0)` / `est.` + `title` tooltips clarifying settled vs in-flight/late-adjusted charges per CPO §3.5).
- [ ] 1.8 Update existing unit/RTL tests (`test/api-usage-section.test.tsx`, `test/components/settings/api-usage-breakdown.test.tsx`, `test/components/dashboard/failure-reason-copy.test.ts`) and add targeted assertions for `delegation-funded-pane`, `delegation-banner`, `scope-grant-row`, `workflow-lifecycle-bar`/`chat-surface`, and `today-banner.test.tsx`.
- [ ] 1.9 Run Phase 1 verification in `apps/web-platform`: `npx next typegen`, `npx tsc --noEmit`, `bash scripts/constraint-gates.sh`, and affected Vitest suites (`api-usage-section`, `api-usage-breakdown`, `failure-reason-copy`, `today-banner`, `prompt-version-stability`, `opencode-ui-copy-guard`, `opencode-route-config`).

## Phase 2 — Canonical KB Sources (`brand-guide.md`, Product, Finance, Marketing, Sales) (`OD08-W1`)

- [ ] 2.1 Update `knowledge-base/marketing/brand-guide.md` per CMO §1 (Claim-Plus-Control bullet 2, append 2 OD-08 Banned Claims bullets, Do's, General register, Value Props, Example Phrases, X/Twitter, Website, Blog — preserving `blog-audience-contract.test.ts` anchor headings).
- [ ] 2.2 Update Product & Finance canonicals per CPO §2 & CFO §1.2–1.3:
  - `knowledge-base/overview/vision.md`
  - `knowledge-base/product/pricing-strategy.md`
  - `knowledge-base/product/business-validation.md`
  - `knowledge-base/product/roadmap.md`
  - `knowledge-base/product/competitive-intelligence.md`
  - `knowledge-base/finance/cost-model.md` (L14–16, L83, L89 retry bifurcation, L119; keep `operations/expenses.md` untouched)
  - `knowledge-base/product/design/icp-realignment/designer-alignment-pack.md` (`Q9` `monthly_spend_limit_usd` + `exposure_status` + Deviation #8)
- [ ] 2.3 Update Marketing & Sales docs per CMO §3:
  - `knowledge-base/marketing/marketing-strategy.md`
  - `knowledge-base/marketing/content-strategy.md`
  - `knowledge-base/marketing/seo-refresh-queue.md`
  - `knowledge-base/marketing/recruitment-messaging-templates.md`
  - `knowledge-base/sales/segment-b-outreach-templates.md`
  - `knowledge-base/sales/segment-b-qualification-scorecard.md`
  - `knowledge-base/sales/battlecards/tier-0-{cursor,dev-agencies-freelancers,devin-cofounder,diy-ai-builders,fractional-cto}.md` (confirm `tier-0-anthropic-cowork.md` untouched)

## Phase 3 — Public Web Surfaces (`soleur.ai`) & Legal Lockstep (`OD08-W2` + `OD08-W3`)

- [ ] 3.1 Update all 7 `soleur.ai` `.njk` templates per CMO §2 (keeping HTML FAQs and `FAQPage` JSON-LD 100% verbatim synced, zero public prices, zero OpenRouter mentions):
  - `plugins/soleur/docs/index.njk`
  - `plugins/soleur/docs/pages/ai-cto.njk` (+ `FAQPage` JSON-LD)
  - `plugins/soleur/docs/pages/pricing.njk` (+ `FAQPage` JSON-LD)
  - `plugins/soleur/docs/pages/about.njk`
  - `plugins/soleur/docs/_includes/page-freshness.njk`
  - `plugins/soleur/docs/llms.txt.njk`
  - `plugins/soleur/docs/pages/company-as-a-service.njk`
- [ ] 3.2 Update all 3 affected post-cutoff blog posts per CMO §2.8–2.10 (adding `updated: 2026-12-25`, keeping title/seoTitle/slug/H1/description verbatim, zero jargon/backticks):
  - `plugins/soleur/docs/blog/production-readiness-checklist-non-technical-founder.md`
  - `plugins/soleur/docs/blog/fractional-cto-vs-dev-agency-vs-ai-cto.md` (+ `FAQPage` JSON-LD sync)
  - `plugins/soleur/docs/blog/lovable-bolt-mvp-to-production.md`
- [ ] 3.3 Update canonical legal docs, Eleventy mirrors, and `LEGAL_DOC_SHAS` per CLO Item L3.1 (Option B default — keep `terms-and-conditions.md`, `TC_VERSION = "2.6.2"`, `sub-processors.md`, `article-30-register.md`, `article-30-2-register.md`, `customer-dpa-register.md`, and `## Vendor DPA Status` untouched unless operator selects Option A at `OD-08-FREEZE`):
  - `docs/legal/data-protection-disclosure.md` & `plugins/soleur/docs/pages/legal/data-protection-disclosure.md` (§2.3(o), §2.3(w), `Last Updated` + mirror hero date `December 25, 2026`)
  - `docs/legal/privacy-policy.md` & `plugins/soleur/docs/pages/legal/privacy-policy.md` (`Last Updated` + mirror hero date `December 25, 2026`)
  - `docs/legal/gdpr-policy.md` & `plugins/soleur/docs/pages/legal/gdpr-policy.md` (`Last Updated` + mirror hero date `December 25, 2026`)
  - Recompute `sha256sum` on all 3 canonical docs and update `apps/web-platform/lib/legal/legal-doc-shas.ts`.
- [ ] 3.4 Update non-frozen legal instruments, compliance posture, and `$2.60` assessments per CLO Item L3.2–L3.5:
  - `knowledge-base/legal/segment-b-design-partner-agreement-draft.md` (Part 1, §4.2(b)–(d), Schedule A, Order Block)
  - `knowledge-base/legal/delegation-consent-side-letter-template.md` (`template_version: 2.1.0`, `BYOK_SIDE_LETTER_VERSION = "1.0.0"` unchanged, Recitals, §1.1, §1.3, §6.2, §8.2)
  - `knowledge-base/legal/compliance-posture.md` (dated HTML comment conditioned on merge, N1 hygiene fix, Legal Documents dates for DPD/PP/GDPR, `#4625 / PR #4627` in-cell correction + sibling `Superseded 2026-12-25 (#14514)` blockquote)
  - `knowledge-base/legal/art-22-assessments/PA-22.md` & `knowledge-base/legal/data-processing-agreements/anthropic.md` (`$2.00` → `$2.60` + best-effort framing)
- [ ] 3.5 Run Eleventy build + critical-CSS screenshot gate (`SOLEUR_DOCS_OFFLINE=1 npm run docs:build`, start static server, `node plugins/soleur/docs/scripts/screenshot-gate.mjs`) and verify all 5 legal CI gates (`check-tc-document-sha.sh`, `lint-legal-mirror-drift-baseline.sh --base origin/main`, `lint-legal-scope-block-placement.sh --base origin/main`, `lint-legal-registers.sh`, `check-pa-22.sh`, `legal-doc-consistency.test.ts`, `legal-doc-shas-guard.test.ts`).

## Phase 4 — ADR & Domain-Model Amendments (`OD08-W5`)

- [ ] 4.1 Append dated `## Amendment — 2026-12-25 (#14514)` addenda to `ADR-040`, `ADR-042`, `ADR-045`, and `ADR-344` (leaving `ADR-030`, `ADR-041`, and archived specs untouched).
- [ ] 4.2 Update `knowledge-base/engineering/architecture/domain-model.md` `BR-BYOK-1` prose (preserving `BR-BYOK-1` ID and unbackticked migration filenames) and verify `plugins/soleur/test/c4-count-parity.test.sh` and domain-model drift checks pass.

## Phase 5 — Active `.pen` Wireframes & Headless PNG Re-Exports (`OD08-W6`)

- [ ] 5.1 Load `PENCIL_CLI_KEY` from Doppler (`soleur/dev`, read-only, `set +x`, never printed) into `PEN_CLI_KEY` and verify headless `@pen.dev/cli` health (`check_deps.sh`); halt/escalate loudly if unavailable (CTO T5).
- [ ] 5.2 Update all 6 active `.pen` files per CPO §4 and re-export all affected PNGs via headless `@pen.dev/cli`:
  - `knowledge-base/product/design/icp-realignment/homepage-hero-ai-engineering-department.pen`
  - `knowledge-base/product/design/icp-realignment/design-partner-application.pen`
  - `knowledge-base/product/design/icp-realignment/partner-mode-home.pen`
  - `knowledge-base/product/design/runaway-guard/l5-runaway-guard-surfaces.pen` (incl. ADR-041 rolling `1-hour` fix in Frames 03a/03c & Frame 02 cap wording)
  - `knowledge-base/product/design/mobile-phase-3/mobile-phase-3-tables-and-sheets.pen` (`EST. LIMIT LEFT`)
  - `knowledge-base/product/design/byok-cost-tracking/workflow-cost-breakdown.pen` (Frames 01–06 header + footnotes + empty state)
- [ ] 5.3 Verify zero layout/clipping problems, WCAG 2.2 AA contrast at desktop & 390px, updated PNG SHA-256 hashes, and untouched SHA-256 on historical OpenRouter `.pen` files.

## Phase 6 — Deterministic §5A/§5B Financial-Claim Regression Guards (`OD08-W7`)

- [ ] 6.1 Create `apps/web-platform/test/financial-claim-census-guard.test.ts` implementing Guard 1 of `## Guard Contract` (structural root walk, non-vacuity floors, symlink refusal, `**Last Updated:**`-only paren-depth `*(...)*` stripping, clause-scoped negation handling, and all 6 mutation-matrix fixtures).
- [ ] 6.2 Register `test/financial-claim-census-guard.test.ts` in `apps/web-platform/test/repo-wide-suites.ts` and verify both `financial-claim-census-guard.test.ts` and `repo-wide-containment.test.ts` pass green.
- [ ] 6.3 Extend `plugins/soleur/test/segment-b-positioning-guard.test.ts` (`BANNED` + Guard 2 mutation fixtures) to enforce OD-08 banned financial claims on built `_site/`, `segment-b-outreach-templates.md`, and open `seo-refresh-queue.md` rows (CMO-C4), and run `bun test plugins/soleur/test/{segment-b-positioning-guard,marketing-content-drift,seo-aeo-drift-guard,blog-audience-contract}.test.ts` + `blog-jargon-scan.sh`.

## Phase 7 — Counsel Attestation, Verification & Pre-Merge Sign-Off (`OD08-W8a` + `OD08-W8b`)

- [ ] 7.1 Run `soleur:legal:clo` final diff verification and commit `knowledge-base/legal/audits/2026-12-counsel-review-14514.md` (conditioned on merge; zero `DETERMINATION_PATTERN` strings; verify `scripts/lint-legal-registers.sh` passes).
- [ ] 7.2 Audit `git diff origin/main...HEAD --name-status` to confirm zero edits to frozen files (`expenses.md`, `sub-processors.md`, `customer-dpa-register.md`, `tc-version.ts`, `terms-and-conditions.md`, `article-30*-register.md`, `ADR-030`, `ADR-041`, `.env.example`, `opencode-route-config.ts`).
- [ ] 7.3 Run full affected local validation gates (`node apps/web-platform/scripts/lint-fixture-content.mjs`, `npx --no-install markdownlint-cli2`, all Phase 1/3/4/6 gates) and verify CI's required checks pass on the pushed head.
- [ ] 7.4 Obtain written pre-merge sign-off from Operator + CPO + CFO + CLO + CMO + CTO, assign `#14514` to the active Phase 4 milestone, merge, and verify live on `soleur.ai` and `app.soleur.ai` (removing the `OD-08` blocker on `#14404` PR D).
