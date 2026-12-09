# Tasks: Publish Beat 2 Hosted-Memory Announcement and Refresh Beat 1 Hosted Status

Plan: `knowledge-base/project/plans/2026-12-09-feat-kb-semantic-beat2-publish-and-beat1-refresh-plan.md`
Branch: `feat-one-shot-kb-semantic-beat1-beat2`

## Phase 1: Beat 2 Blog Post, OG Image, Redirect Parity, and Distribution Unpark

- [x] 1.1 Generate bespoke 1200x630 textless OG image at `plugins/soleur/docs/images/blog/og-ai-team-remembers-company-decisions-privately.png`
  - [x] 1.1.1 Author a temporary dark-and-gold Solar Forge vector SVG in `/tmp` matching `og-company-notes-disappear-when-you-rephrase.png` (textless, `#0A0A0A`/`#141414` grid, `#C9A962`/`#D4B36A` accents, distinct hosted-workspace memory visual)
  - [x] 1.1.2 Render via `/usr/bin/rsvg-convert -w 1200 -h 630`, remove the `/tmp` SVG, verify `file` reports `PNG image data, 1200 x 630`, and visually inspect with Read tool
- [x] 1.2 Create `plugins/soleur/docs/blog/2026-12-09-ai-team-remembers-company-decisions-privately.md`
  - [x] 1.2.1 Add Eleventy frontmatter (`title`, `seoTitle`, unquoted `date: 2026-12-09`, 148-char `description`, `ogImage: "blog/og-ai-team-remembers-company-decisions-privately.png"`, `pillar: billion-dollar-solo-founder`, `tags: [product, ai-memory, solo-founder, build-in-public]`; no `permalink:` key)
  - [x] 1.2.2 Publish founder-approved `## Founder Blog` body from `2026-12-08-kb-semantic-stage3-hosted-ga.md` (omit `_Editorial note:` and duplicate H3 title, promote `###` to `##`, split paragraph 2 `: your` -> `. Your` for `#9579 Guard 1`, keep line 92 `Soleur pairs exact word matching with a compact open-source` verbatim for `Test 2c2`)
  - [x] 1.2.3 Add `## Frequently Asked Questions` (3 General-register Q&As grounded strictly in approved body facts) and matching `<script type="application/ld+json">` `FAQPage` block (verbatim `acceptedAnswer.text` match, `#9579 Guard 1` clean)
- [x] 1.3 Add `"2026-12-09-ai-team-remembers-company-decisions-privately" = "ai-team-remembers-company-decisions-privately"` to `local.blog_redirect_pairs` in `apps/web-platform/infra/seo-bulk-redirects.tf`
- [x] 1.4 Update `knowledge-base/marketing/distribution-content/2026-12-08-kb-semantic-stage3-hosted-ga.md`
  - [x] 1.4.1 Flip frontmatter to `publish_date: 2026-12-11` and `status: scheduled` and remove the parked HTML comment
  - [x] 1.4.2 Update Discord, X/Twitter Tweet 3, and LinkedIn Personal URLs to `https://soleur.ai/blog/ai-team-remembers-company-decisions-privately/` with standard `utm_source`/`utm_medium`/`utm_campaign=ai-team-remembers-company-decisions-privately` params (verify X Tweet 3 weighted length `<= 280`)

## Phase 2: Beat 1 Fact-Only Refresh (Ahead of `2026-12-10` Publish)

- [x] 2.1 Refresh `plugins/soleur/docs/blog/2026-12-07-company-notes-disappear-when-you-rephrase.md`
  - [x] 2.1.1 Add unquoted `updated: 2026-12-09` to frontmatter while keeping `title`, `seoTitle`, `date: 2026-12-07`, `description`, `ogImage`, `pillar`, `tags`, metrics, tone, and structure intact
  - [x] 2.1.2 Update `**Where it is live today.**`, FAQ #4 visible answer, and `FAQPage` JSON-LD #4 `acceptedAnswer.text` verbatim to reflect live Stage 3 GA hosted workspaces (all three checks closed as of `2026-12-08`), ensuring zero `#9579 Guard 1` violations
- [x] 2.2 Refresh `knowledge-base/marketing/distribution-content/2026-12-07-company-notes-disappear-when-you-rephrase.md`
  - [x] 2.2.1 Update hosted-availability statements consistently across Discord, X/Twitter Tweet 5 (update `-- N chars:` label), IndieHackers, Reddit, LinkedIn Personal, LinkedIn Company Page, and Bluesky (keep raw Bluesky length `<= 300` chars)
  - [x] 2.2.2 Preserve frontmatter (`publish_date: 2026-12-10`, `status: scheduled`, `channels`), benchmark metrics, tone, URLs, and UTMs

## Phase 3: Campaign Calendar & Content Strategy Refresh

- [x] 3.1 Refresh `knowledge-base/marketing/campaign-calendar.md` from all `knowledge-base/marketing/distribution-content/*.md` frontmatter for `2026-12-09` (`last_updated: 2026-12-09`, Upcoming includes Beat 1 `2026-12-10` and Beat 2 `2026-12-11`, Published includes `2026-12-08` Stage 2 Beat 1, Stale Draft ages updated)
- [x] 3.2 Update `knowledge-base/marketing/content-strategy.md` (`last_updated: 2026-12-09`, Gap 17, Pillar 2 table row, and quarterly schedule) to remove stale "hosted web accounts stay off" / "gated on `#13364`, `#13365`, `#13366`" wording and record Beat 1's refresh + Beat 2's publication

## Phase 4: Verification

- [x] 4.1 Run Eleventy build and blog/redirect parity checks (`SOLEUR_DOCS_OFFLINE=1 npm run docs:build`, `bash scripts/validate-blog-links.sh`, `bash plugins/soleur/skills/seo-aeo/scripts/validate-seo.sh _site`)
- [x] 4.2 Run jargon, Liquid, and character-budget checks (`blog-jargon-scan.sh` on both posts, `lint-distribution-content.sh` on both distribution files, Python check confirming Beat 1 Bluesky `<= 300` raw chars, negative grep confirming zero stale "stay off / remain off / keeping it turned off / Not yet for customer" text)
- [x] 4.3 Run test suites (`bun test plugins/soleur/test/distribution-content-format.test.ts plugins/soleur/test/marketing-content-drift.test.ts plugins/soleur/test/seo-aeo-drift-guard.test.ts plugins/soleur/test/redirect-tombstones.test.ts plugins/soleur/test/validate-seo.test.ts plugins/soleur/test/blog-audience-contract.test.ts`) and `python3 scripts/lint-anthropic-content-position.py`
- [x] 4.4 Audit every `ogImage:` across `plugins/soleur/docs/blog/*.md` to confirm zero missing PNGs under `plugins/soleur/docs/images/`
