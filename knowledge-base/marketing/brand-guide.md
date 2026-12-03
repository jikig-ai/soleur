---
last_updated: 2026-09-25
last_reviewed: 2026-06-01
review_cadence: quarterly
owner: CMO
depends_on:
  - knowledge-base/product/business-validation.md
---

# Soleur Brand Guide

## Identity

### Mission

Soleur exists to solve one engineering problem: enabling a single founder to build, ship, and scale a billion-dollar company. We are building the Company-as-a-Service platform -- a full-stack AI organization that reviews, plans, builds, remembers, and self-improves. Every decision the founder makes teaches the system. Every feature or project gets better and faster than the last.

The name Soleur is a portmanteau of Solo and Solar -- entrepreneur energy and light to better the world.

### Target Audience

Solo founders who think in billions. Technical builders who refuse to accept that scale requires headcount. People who see the billion-dollar solo company not as science fiction, but as an engineering problem waiting to be solved.

### Who Is Soleur For?

| Segment | Description | Default channels |
|---------|-------------|-----------------|
| Technical builders | Founders who code, use Claude Code, think in systems. The beachhead audience. | HN, GitHub, Discord, docs |
| Non-technical founders | Founders who use AI tools (ChatGPT, Notion) but don't code. Want business leverage, not technical leverage. | Blog, website, LinkedIn, X/Twitter, onboarding content |

The blog is written for non-technical founders by default (see `### Blog` under Channel Notes). Technical write-ups live on GitHub or in the docs, not on the blog. This reverses the 2026-03-29 routing (#1004), which sent the blog to technical builders; it changed on 2026-09-25 (#8774) after a mechanism-first post was rejected for losing its non-technical reader.

### Positioning

Soleur is not a copilot. Not an assistant. It is a full AI organization -- 60+ agents, 60+ skills, and compounding knowledge -- that operates as every department from strategy to shipping. The brand energy mirrors Tesla and SpaceX: audacious, mission-driven, future-focused. We lead with the ambitious platform vision, never the plugin description.

**Tagline:** The Company-as-a-Service Platform

**Thesis:** "The first billion-dollar company run by one person isn't science fiction. It's an engineering problem. We're solving it."

**General thesis (non-technical channels):** "Running a company alone shouldn't mean doing everything alone. Soleur gives you a full team of AI specialists -- marketing, legal, operations, finance -- that learn your business and work together."

> **[2026-03-22 Business Validation Review]** The positioning statement, tagline, and thesis remain valid -- user research confirmed the CaaS vision resonates strongly with founders. However, "terminal-first workflow" is no longer a positioning asset. The positioning must be delivery-agnostic: accessible from any device, not tied to a specific development environment. The phrase "operates as every department from strategy to shipping" holds. What changes is the access surface, not the mission. When the web platform ships, positioning language should emphasize "accessible anywhere" alongside the existing "full AI organization" framing. No changes to mission or thesis required.

## Founder

- **Name:** Jean Deruelle
- **Role:** Founder & CEO
- **Company:** Jikigai (legal entity), operating Soleur (product)

Use this section as the authoritative source when any skill or agent needs to attribute content, generate About pages, produce author schema, or write LinkedIn Personal posts in the founder's voice. Never infer the founder's name from org names, GitHub handles, or domain slugs.

## Voice

### Brand Voice

Ambitious-inspiring. Bold, forward-looking, energizing. The voice of Soleur is the voice of someone who has already seen the future and is building it right now. We speak like Vercel markets -- with conviction, precision, and an undercurrent of inevitability.

**Core adjectives:** Bold. Forward-looking. Energizing. Mission-driven. Precise.

### Tone Spectrum

| Context | Tone | Example |
|---------|------|---------|
| Marketing / Hero | Maximum ambition, declarative | "Build a Billion-Dollar Company. Alone." |
| Product announcements | Confident, concrete | "60+ agents. Every department. From idea to shipped." |
| Technical docs | Clear, precise, no fluff | "The compound skill chains two agents sequentially." |
| Community / Discord | Direct, collaborative, still bold | "Shipped. Try it and tell us what breaks." |
| Error messages | Honest, actionable | "Agent failed. Here's the log. Here's the fix." |
| Non-technical founders | Clear, outcome-focused, no jargon | "Your AI marketing team writes copy, plans campaigns, and tracks competitors -- without you hiring anyone." |

### Do's and Don'ts

**Do:**

- Lead with what becomes possible, not what the tool does
- Use declarative statements ("Build at scale" not "Try building at scale")
- Frame the founder as the decision-maker, the system as the executor
- Use concrete numbers when available (60+ agents, 60+ skills)
- When referencing a public tool, platform, company, or product by name in marketing content, include its official website URL and/or verified social media handle if available. This increases credibility, helps readers discover the referenced entity, and invites engagement from the referenced party (retweets, quotes, shares). Verify handles via the entity's official website or verified account — never guess. If the handle cannot be verified, include the website URL only. Do not include handles for competitors in comparison posts.

> **Numbers: soft floors in prose.** Use "60+ agents" and "60+ skills" in static documentation and marketing prose. The live site renders exact counts from the filesystem via `{{ stats.agents }}` / `{{ stats.skills }}` -- never duplicate the exact count in prose, where it will drift as new agents and skills ship. Soft floors stay accurate across releases.

> **[2026-10-06 Homepage computed counts (#9579)]** Pages that set `summaryCounts: computed` in their frontmatter (the homepage only) render the live `{{ stats.agents }}` / `{{ stats.skills }}` counts in prose, because the hero, the FAQ answer, the final CTA and the page summary would otherwise contradict the stat strip beside them. Pricing, about, vision, agents, skills, blog posts and static prose keep the soft floor. The stats line quoted under the 2026-03-22 Business Validation note below is a static-prose use and keeps the floor. Pinned by "#9579 Guard 2" in `plugins/soleur/test/seo-aeo-drift-guard.test.ts`; do not quote an exact count in this guide (`marketing-content-drift.test.ts` Test 1 rejects stale literals).

- Write like the future is already here
- Use "we" when speaking as Soleur, "you" when addressing the founder
- Keep sentences short and punchy in marketing copy
- When writing for non-technical founders: define technical terms on first use, lead with business outcomes, use "your AI team" instead of "60+ agents," and explain concepts in business terms (e.g., "knowledge base" = "your company's institutional memory")

**Don't:**

- Say "AI-powered" or "leverage AI" -- the entire platform is AI; saying it is redundant
- Use "just" or "simply" -- these minimize the ambition
- Say "assistant" or "copilot" -- Soleur is an organization, not a helper
- Say "terminal-first" or "CLI-native" as a positioning advantage -- the delivery pivot requires device-agnostic language [added 2026-03-22, per business validation]
- Hedge with "might," "could," or "potentially"
- Use startup jargon ("disrupt," "synergy," "move the needle")
- Over-explain -- trust the reader's intelligence
- Use emojis in formal marketing copy (acceptable in Discord)
- Call it a "plugin" or "tool" in public-facing content -- it is a platform. **Exception:** "plugin" is permitted in literal CLI commands (`claude plugin install`), in legal documents where "Plugin" is a defined term, and in technical documentation describing the installation mechanism
- Assert a competitor's revenue, ARR, or customer count as fact in published copy [added 2026-07-20, per #6768 -- second stale-figure incident on a published surface]. Cite verifiable signals instead -- funding rounds, headcount, or public pricing. Vendor-reported metrics get explicit attribution ("Polsia reports...", "third-party estimates range from...") or get omitted. This applies to rendered copy **and** to machine-ingested structured data (JSON-LD `acceptedAnswer`, `og:description`), which answer engines quote verbatim with no page context

### Audience Voice Profiles

Two registers share the same brand identity (bold, mission-driven, precise). They differ in vocabulary, explanation depth, and proof points.

**Technical register** (default for HN, GitHub, Discord, docs):

- Use engineering metaphors and developer-native terms freely
- Proof points: "420+ merged PRs," "60+ agents, 60+ skills," "brainstorm-plan-implement-review-compound lifecycle"
- Assume the reader understands agents, CLI, workflows, and software development concepts
- "Trust the reader's intelligence" applies -- don't over-explain

**General register** (default for the blog, website, LinkedIn, X/Twitter, onboarding content):

- Plain language -- no jargon without immediate definition in the same sentence
- Proof points: "saves 15+ hours/week on marketing, legal, and ops," "handles 7 of the 8 jobs you're doing alone," "remembers everything about your business"
- Use business analogies: "your AI team" not "60+ agents," "your company's memory" not "compounding knowledge base," "AI specialists" not "domain leader agents"
- Key term glossary for inline definitions:
  - **Agents** = "AI specialists that handle specific business functions"
  - **Skills** = "workflows the AI team follows to get things done"
  - **Knowledge base** = "your company's institutional memory -- everything your AI team learns stays and compounds"
  - **Compounding** = "gets smarter the more you use it"
  - **Cross-domain coherence** = "your marketing agent knows what your legal agent decided"
- "Explain, don't dumb down" -- maintain confidence and precision, just use accessible vocabulary

### Value Proposition Framings

> **[2026-03-26 Synthetic Research Review]** Tested three framings against 10 synthetic founder personas. Pain-point framing won 7/10. CaaS framing requires market education a bootstrapped company can't afford. Tool-replacement failed for pre-revenue founders (6/10 of the cohort) who don't have tool spend to replace. These findings are hypotheses to validate in real interviews.

**Primary framing (pain-point):** "Stop hiring, start delegating"

- Use: Landing page hero, outbound messaging, first-contact copy
- Pitch: "You're doing 8 jobs. Soleur helps you tackle 7 of them — marketing campaigns, legal contracts, competitive analysis, financial planning — delegated to AI agents that remember everything about your business."
- Why: Near-universal problem recognition. "You're doing 8 jobs" describes every solo founder's lived experience. Softened claim ("helps you tackle" not "handles") for pragmatist credibility.
- Segment: Best for $10K-50K MRR founders at the hire/don't-hire fork

**Memory-first variant (recommended for A/B test):** "The AI that already knows your business"

- Use: A/B test against primary framing on landing page
- Pitch: "Every time you use Soleur, it learns more about your company. Your marketing agent knows your brand guide. Your legal agent knows your compliance requirements. Your product agent knows your competitive landscape. One compounding knowledge base across 8 departments."
- Why: "Memory" / persistent context generated the strongest unprompted positive reactions across 4 personas. This is the feature that separates Soleur from "just use ChatGPT." Not one of the three tested framings — emerged from cross-cutting analysis.
- Segment: Best for pre-revenue enthusiasts who already use ChatGPT and are frustrated by context loss

**CaaS framing (secondary, education-heavy):** "Your AI company" — retain for deep content (blog posts, case studies) where there's space to explain the concept. Not suitable for headlines or first-contact messaging.

**Tool-replacement framing (retire as primary):** "One platform, 8 departments" — demote to secondary proof point on the pricing page for later-stage founders. Not suitable for headlines. The $765-3,190/month comparison only resonates with $15K+ MRR founders with established tool stacks.

**Trust scaffolding (add to all framings):** All three framings lacked trust signals. Add phrases like "human-in-the-loop," "starting point, not final answer," or "your expertise, amplified" to address the #1 objection across 8/10 personas: "What if the output is wrong?"

### Example Phrases

**Announcements:**

- "Every department. From idea to shipped."
- "Your AI organization just got smarter."
- "One founder. Full-stack AI. No compromises."

**Product descriptions:**

- "You decide. Agents execute. Knowledge compounds."
- "Not a copilot. Not an assistant. A full AI organization that reviews, plans, builds, remembers, and self-improves."
- "Designed, built, and shipped by Soleur -- using Soleur."
- "Stop hiring. Start delegating." _[Added 2026-03-26: lead pain-point framing]_
- "The AI that already knows your business." _[Added 2026-03-26: memory-first variant for A/B testing]_

**Community replies:**

- "Shipped. Let us know what you build with it."
- "Good catch. Fix is in, deploying now."
- "That's the right instinct. Here's how to wire it up."

**Error / system messages:**

- "Agent failed on step 3. Logs attached. Retrying with fallback."
- "Knowledge base updated. 4 new learnings captured."

## Visual Direction

### Color Palette

The visual identity follows the **Solar Forge** direction: raw power being shaped by one person's judgment. Energy against darkness. Two formally-approved palettes ship together: **Solar Forge** (dark, default) and **Solar Radiance** (light, forge at dawn). The system theme toggle picks between them; never invert tokens at runtime.

#### Solar Forge (dark, default)

| Role | Hex | Usage |
|------|-----|-------|
| Background | `#0A0A0A` | Page and canvas background |
| Surface | `#141414` | Cards, panels, elevated surfaces |
| Border | `#2A2A2A` | Dividers, card borders, subtle structure |
| Gold Accent | `#C9A962` | Section labels, icons, highlights |
| Gold Gradient Start | `#D4B36A` | CTAs, buttons (left/top) |
| Gold Gradient End | `#B8923E` | CTAs, buttons (right/bottom) |
| Text Primary | `#FFFFFF` | Headlines, body text |
| Text Secondary | `#848484` | Subheadlines, descriptions |
| Text Tertiary | `#6A6A6A` | Captions, metadata, timestamps |

#### Solar Radiance (light)

**Approved for production.** Use these token names in CSS custom properties and Tailwind theme config; never raw hex in components.

**Backgrounds**

| Token | Hex | oklch | Usage |
|-------|-----|-------|-------|
| `--bg-base` | `#FBF7EE` | `oklch(0.973 0.014 90)` | Page and canvas background. Warm cream, not stark white -- preserves the Solar metaphor. |
| `--bg-surface-1` | `#F4EEDF` | `oklch(0.945 0.022 88)` | Cards, panels, primary elevation. |
| `--bg-surface-2` | `#EDE4CC` | `oklch(0.910 0.034 87)` | Inset wells, secondary elevation, hover states. |
| `--bg-accent-surface` | `#F8EFD4` | `oklch(0.948 0.041 91)` | Honey wash for promoted regions (highlight banners, "what's new" cards). |

**Text**

| Token | Hex | oklch | Usage |
|-------|-----|-------|-------|
| `--text-primary` | `#1A1612` | `oklch(0.180 0.008 60)` | Headlines, body text. "Forge ink" -- warm near-black, not pure black. |
| `--text-secondary` | `#5C5043` | `oklch(0.405 0.018 65)` | Subheadlines, descriptions. |
| `--text-muted` | `#6F6353` | `oklch(0.475 0.020 65)` | Captions, metadata, timestamps. Tuned darker than naive taupe to clear AA body. |
| `--text-on-accent` | `#1A1612` | `oklch(0.180 0.008 60)` | Text placed on the gold CTA gradient. Forge ink on gold = 8:1. Never use white on gold; it fails AA. |

**Borders / dividers**

| Token | Hex | oklch | Usage |
|-------|-----|-------|-------|
| `--border-default` | `#D8C9A6` | `oklch(0.835 0.045 88)` | Subtle dividers, card borders. Decorative -- exempt from WCAG 1.4.11 (3:1 only required when the border is the sole indicator of a UI component boundary). |
| `--border-emphasized` | `#9B8857` | `oklch(0.610 0.058 84)` | Active inputs, focused tabs, structural rules where the border conveys state. Hits 3.0-3.2:1 across all surfaces. |

**Accents**

| Token | Hex | oklch | Usage |
|-------|-----|-------|-------|
| `--accent-gold-fill` | `#C9A962` | `oklch(0.740 0.097 85)` | Same gold as dark mode. Use as a fill color (CTA gradient stop, badge background, icon fill on dark surface). Do **not** use as foreground text on light surfaces -- contrast against cream is 2.1:1. |
| `--accent-gold-fg` | `#9C7A2E` | `oklch(0.560 0.103 75)` | The light-mode gold for foreground use: icons, ALL-CAPS section labels, link color, gold-on-light text. 3.2-3.7:1 (≥ AA non-text and large text). |
| `--accent-gold-text` | `#7A5E1F` | `oklch(0.460 0.095 72)` | Deeper bronze for body-weight text that must read as gold (rare; prefer `--accent-gold-fg` for ALL-CAPS labels). 4.8-5.7:1. |
| `--accent-gradient-start` | `#D4B36A` | `oklch(0.770 0.103 86)` | CTA gradient (left/top). Pairs with text-on-accent. |
| `--accent-gradient-end` | `#B8923E` | `oklch(0.660 0.108 76)` | CTA gradient (right/bottom). Pairs with text-on-accent. |

**WCAG AA verification (Solar Radiance)**

Body text target ≥ 4.5:1, large text & UI components ≥ 3:1. All ratios sRGB-computed.

| Foreground | `--bg-base` | `--bg-surface-1` | `--bg-surface-2` | `--bg-accent-surface` |
|---|---|---|---|---|
| `--text-primary` | 16.82 | 15.54 | 14.19 | 15.67 |
| `--text-secondary` | 7.32 | 6.76 | 6.17 | 6.82 |
| `--text-muted` | 5.48 | 5.06 | 4.62 | 5.10 |
| `--accent-gold-fg` (large/UI) | 3.75 | 3.46 | 3.16 | 3.49 |
| `--accent-gold-text` (body) | 5.70 | 5.26 | 4.81 | 5.30 |
| `--border-emphasized` (UI) | 3.24 | 3.00 | 2.74 | 3.02 |

`--text-on-accent` (`#1A1612`) on the CTA gradient: **8.00:1** at the start stop, **6.18:1** at the end stop -- AA body throughout the gradient.

`--border-emphasized` on `--bg-surface-2` is 2.74:1 (below 3:1). Mitigation: when the emphasized border is the sole indicator of a UI state, also apply a thicker stroke (2px) or pair with a `--accent-gold-fg` accent. Designer review required before shipping a component that places emphasized borders directly on surface-2.

### Typography

Scope-aware typography: the **marketing surface** (Eleventy site at `plugins/soleur/docs/**`, X/LinkedIn banners, landing pages) leads with Cormorant Garamond headlines; the **web-platform dashboard** (`apps/web-platform/**`) uses Inter app-wide for headlines and body to match the operator-tool reading. The serif is a marketing differentiator, not a dashboard requirement (#3556).

| Role | Font | Weight | Notes |
|------|------|--------|-------|
| Headlines (marketing site, banners, landing) | Cormorant Garamond | 500 | Serif -- deliberately distinguishes from every dev tool |
| Headlines (web-platform dashboard) | Inter | 500-600 | Operator surface; sans-only by design (#3556) |
| UI / Body | Inter | 400-600 | Clean, legible, industry standard |
| Data / Code | JetBrains Mono | 400 | Monospace for technical content |
| Section Labels | Inter | 600 | 12px, letterSpacing 3, gold color, ALL CAPS |
| Logo Wordmark | Inter | 500 | letterSpacing 4, spaced-out "SOLEUR" |

### Style

- **Metaphor (dark / Solar Forge):** A forge. Raw power being shaped by one person's judgment. Energy against darkness.
- **Metaphor (light / Solar Radiance):** A forge at dawn. Same forge, same gold, first light catching the metal. Embers visible as warmth, not blaze. The ambition is unchanged -- the moment is emergence, not eruption. Cream is parchment, not paper; gold is sunlit, not lit-from-behind.
- **Corners:** Sharp (0px border-radius) in both palettes. Architectural precision. No rounded corners.
- **Logo:** Gold Circle -- a circular gold stroke containing a serif "S", paired with the spaced-out "SOLEUR" wordmark. In Solar Radiance, the stroke uses `--accent-gold-fg` (`#9C7A2E`) so the logo reads cleanly against cream; the wordmark uses `--text-primary`.
- **Imagery (dark):** Dark backgrounds with gold accents. Minimal, structural. No stock photos of people shaking hands.
- **Imagery (light):** Cream/parchment backgrounds with bronzed-gold accents. Same minimal, structural language -- never beige corporate, never airy "wellness app." If a screenshot or render is shipped in both modes, the composition stays identical and only the surface tokens swap. No stock photos.
- **Motion:** Subtle, purposeful. No bouncing or playful animations. Dark mode reads as "light emerging from darkness"; light mode reads as "structure catching daylight" -- the same restraint, mirrored.
- **Density:** Generous whitespace. Let the content breathe. The emptiness is part of the power. Holds in both palettes.

## Channel Notes

### Discord

- Tone shifts slightly casual but retains the boldness. Direct, collaborative, builder-to-builder.
- Emojis are acceptable sparingly -- prefer structural ones (arrows, checkmarks) over decorative ones.
- Keep messages concise. If it needs a wall of text, link to docs instead.
- Announcements should still carry the brand energy: declarative, concrete, forward-looking.
- Engage with the community as equals who are building the future together.
- Example announcement: "New: SEO + AEO for your docs site. One skill, three sub-commands. Ship it."
- Example reply: "Good question. The compound skill handles that -- docs here: [link]"

#### Release Digest

Automated weekly post to #releases (Fridays). These are operational rules for unattended generation — follow exactly:

- **Format:** 3-5 highlight bullets, each one sentence in the shape "what shipped + why it matters to a founder." Close with exactly one remainder line: "…plus N more releases, vA → vB." Total post ≤2000 characters. No @-mentions, no contributor names, no commit hashes, no links unless they appear in the release notes.
- **Selection rubric:** rank candidate releases by (1) founder impact — something a user can now do, stop doing, or stop worrying about; (2) breadth — affects most users, not one niche config; (3) novelty — new capability beats fix beats chore. Never rank by commit count, diff size, or release frequency.
- **Tone:** declarative, concrete, builder-to-builder. Lead each bullet with the outcome, not the component name. State only what shipped — no roadmap promises, no hype adjectives ("game-changing," "massive"), no "just/simply," no "AI-powered." Use a number only if it appears verbatim in the source release notes. Structural emoji (arrows, checkmarks) sparingly; decorative emoji never.
- **Example highlight:** "Release notifications now land in Slack instead of Discord DMs — your team sees ships where they already work."
- **Quiet week (zero user-facing releases — internal-infra-only weeks count as quiet):** post one line only, e.g. "Quiet week at the forge — heads-down on the next release. See you next Friday." Never pad with filler highlights or restate old releases as new.

### GitHub

- Maximum technical precision. No marketing language in issues or PRs.
- Commit messages and PR descriptions should be clear and factual.
- Issue responses: acknowledge, explain, resolve. No hedging.
- README and public-facing repo content can carry brand voice but stays grounded in what the software does.
- Use "Soleur" (capitalized) consistently, never "soleur" in prose.
- Example issue response: "Confirmed. The agent resolver doesn't recurse into nested skill directories. Fix in #74."
- Example PR description: "Add brand-architect agent and discord-content skill. Enables interactive brand workshops and Discord content generation from brand guide."

### X/Twitter

**Handle:** [@soleur_ai](https://x.com/soleur_ai)

- Full brand voice. Declarative, concrete, no hedging. Every tweet should read like a statement, not a question.
- **Thread format:** Hook tweet (standalone value, no "thread" announcement) > Numbered body tweets (2/ 3/ 4/) > Final tweet with article link and one-line CTA.
- **280-character limit** is enforced per tweet during generation, not as a post-hoc trim.
- Hook-first: the first tweet must deliver a complete, compelling idea that works even if nobody clicks "Show more." No "I just wrote about..." openers.
- Links go in the final tweet only. Mid-thread links break reading flow and reduce impressions.
- No hashtags in body tweets. One relevant hashtag in the final tweet is acceptable if it adds discoverability (e.g., #solofounder, #buildinpublic). Never more than two.
- No emojis in hook tweets. Body tweets may use one structural emoji (arrow, checkmark) per tweet if it aids scanning.
- Metrics and numbers land hardest. Lead with concrete data when available: "420+ merged PRs. 40+ agents. 8 departments. One founder."
- **Tagging referenced entities.** When a post references a public tool, platform, company, or product by name (e.g., OpenCode, Cursor, Anthropic), tag its official social handle (e.g., `@opencode`) in the first tweet or primary post. This increases visibility, invites engagement/retweets from the referenced party, and strengthens relationships. Only tag the official handle — verify it via the entity's official website or verified account before including. Do not tag competitor handles in comparison posts. If the handle cannot be verified, omit the tag rather than guessing. Include the official website URL when available.
- Example hook: "The other 70% of running a company is still manual. AI solved coding. Nothing solved the rest."
- Example thread body: "2/ Company-as-a-Service runs every department with AI agents that share a compounding knowledge base. Marketing knows what engineering decided. Legal references the privacy policy. Context flows everywhere."
- Example final tweet: "Full breakdown of what CaaS means and why it matters for solo founders:\n\nhttps://soleur.ai/company-as-a-service/\n\n#solofounder"

#### Ship Tweets (feature-launch)

Voice guidance for the `feature-tweet` skill — a feature **just shipped to
production** announced as a draft short-form post. Sanitization (benefit-only,
no implementation detail, no contributor/customer names) is **enforced** in the
skill's generation prompt and the human approval gate, not by this section.

- **Shape:** a single tweet (hook only) OR a numbered thread of **at most 3**
  tweets (`2/`, `3/`). Ship news is small; do not pad to a full thread.
- **Present-tense "just shipped X."** State what is live now — not "we're excited
  to announce," not future tense. "Shipped." reads stronger than "launching."
- **Lead the build-in-public peer voice** (see `### Audience Voice Profiles` →
  General register): plain language, the founder building in the open. This is
  the hook's primary audience.
- **Land one concrete user-facing benefit for buyers** (see `### Value
  Proposition Framings` → pain-point / memory-first): what the user can now do,
  framed as the outcome, not the feature mechanism. One benefit, not a list.
- **Benefit, not implementation.** Restate the diff as a capability the user
  gains. No file names, no architecture, no "refactored the…".
- **No naked numbers.** Any metric must be verifiable from the PR or omitted.
- Inherits all `### X/Twitter` rules above (280-char/tweet, hook-first, links in
  the final tweet only, no body hashtags). A ship tweet usually has no link —
  omit the final-tweet CTA when there is no destination.

#### Engagement Guardrails

These guardrails apply in both automatic mode (fetch-mentions) and manual mode (Free tier 403 fallback). The human reviewer is the enforcement mechanism.

**Topics to avoid:**

- Political, partisan, or religiously divisive topics
- Competitor criticism or comparisons -- state what Soleur does, never what others lack
- Unverified claims or speculation about roadmap dates
- Anything requiring legal review (pricing commitments, data handling details beyond the privacy policy)
- Trending hashtags or memes with unclear associations -- meanings shift fast

**Exception:** Engaging with #solofounder, #buildinpublic, and AI/developer tooling communities is encouraged even when conversations touch on industry trends. The prohibition targets partisan, religious, and inflammatory topics, not the broader tech ecosystem.

### LinkedIn Personal

- Thought leadership is the primary format. Case studies, reflections on building with AI agents, lessons learned, and honest assessments of what worked and what didn't.
- First-person founder voice. Write as the person behind the company, not as a faceless brand. "I built..." not "We launched..."
- Professional but not corporate. The tone sits between X's punchy brevity and a conference keynote -- substantive, measured, and direct. No buzzwords, no jargon for jargon's sake.
- Aim for ~1,300 characters for optimal organic visibility. Maximum 3,000 characters. Longer posts get truncated behind "see more" -- front-load the hook.
- Hook-first: the opening line must deliver a complete, compelling idea that works in the feed preview. No "Excited to share..." openers.
- Include the article URL naturally in context, not as a standalone CTA at the end.
- One or two relevant hashtags maximum. Prefer #solofounder, #buildinpublic, #AIagents. Never more than two. No hashtag walls.
- Tuesday-Thursday mornings perform best for B2B developer tools content.
- No promotional framing. "Here's what I learned building X" outperforms "Check out our new feature Y" by an order of magnitude on LinkedIn.
- Example post: "Most AI coding tools solve 30% of running a company. The other 70% -- marketing, legal, finance, ops -- is still manual.\n\nI spent the last 6 months building an AI organization that handles all of it. 40+ agents across 8 departments, sharing a compounding knowledge base.\n\nThe surprising part: the hardest problem wasn't the AI. It was getting agents to share context across departments.\n\n[link to article]\n\n#solofounder #buildinpublic"

**When to skip a mention:**

- Abusive, harassing, or spam content
- Off-topic mentions with no connection to Soleur or solo-founder topics
- Mentions that are themselves rage-bait or provocative in tone (thread-level context review is a human reviewer responsibility during the approval step)
- Likely bot accounts (alphanumeric handle pattern, generic or empty display name)
- Threads where replying would amplify negative sentiment
- Mentions that are retweets or quote-tweets of Soleur content -- the RT is sufficient engagement
- Accounts whose mention content creates brand association risk (full account history review is a human reviewer responsibility during the approval step)

**Reply cadence:**

- Maximum 10 replies per engagement session
- Minimum 2-minute gap between posting replies. X's algorithm penalizes rapid-fire bursts that look automated.
- One reply per thread -- do not enter extended back-and-forth. Escalate complex questions to Discord or docs.
- Default to skipping when unsure -- silence is safer than a misaligned reply

**Tone in replies:**

- Match the register of the original tweet (technical question gets a technical answer, casual mention gets a concise acknowledgment)
- Never argue or debate -- state the position once, then disengage
- Credit insight in feature suggestions ("Solid idea. Filed as #N." not "Thanks for the feedback!")
- Maintain a human voice -- avoid phrases that sound templated or auto-generated

#### Profile Banner

| Property | Value |
|----------|-------|
| Dimensions | 1500x500px (3:1 aspect ratio) |
| File | `plugins/soleur/docs/images/x-banner-1500x500.png` |
| Background | `#0A0A0A` with gold gradient edge accents (`#D4B36A` left, `#B8923E` right) |
| Wordmark | "S O L E U R" -- Inter 500, 52px, gold `#C9A962`, centered horizontally, upper third |
| Thesis | "Build a Billion-Dollar Company. Alone." -- Cormorant Garamond 500, 82px, white `#FFFFFF`, centered |
| Metrics | "60+ Agents · 8 Departments · 1 Founder" -- Inter 400, 26px, secondary `#848484`, below thesis |
| Gold accent line | 1px horizontal, 600px wide centered, 40% opacity, at y=325 |
| Mobile safe zone | Center 900px (60%) contains all text -- verified |
| Avatar overlap | Bottom-left clear of critical content |
| Source file | `knowledge-base/product/design/brand/brand-x-banner.pen` |
| Generated with | Pencil MCP (design) + Pillow (PNG export) |

### LinkedIn Company Page

- Official announcement tone, third-person company voice
- Product updates, feature announcements, milestone celebrations
- Professional framing: "Soleur now supports...", "Today we're releasing..."
- ~1,300 chars optimal, 3,000 max
- Link to blog post or docs for details
- Minimal hashtags (1-2 max, same as personal)
- Cross-reference ### LinkedIn Personal for cadence, skip rules, and reply guidelines

#### LinkedIn Page Cover

| Property | Value |
|----------|-------|
| Dimensions | 2256x382px exported at 2x (renders 1128x191, LinkedIn's recommended cover size) |
| File | `plugins/soleur/docs/images/linkedin-cover-1128x191.png` |
| Background | `#0A0A0A` with gold edge accents (`#D4B36A` left, `#B8923E` right), 4px at 2x |
| Thesis | "Build a Billion-Dollar Company. Alone." -- Cormorant Garamond 500, 72px at 2x, white `#FFFFFF`, centered, upper half |
| Metrics | "60+ Agents · 8 Departments · 1 Founder" -- Inter 400, 30px at 2x, secondary `#848484`, below gold line |
| Gold accent line | 1px (2px at 2x) horizontal, 500px wide at 2x, centered, 40% opacity, between thesis and metrics |
| Wordmark | Omitted -- LinkedIn renders the company logo and name directly below the cover |
| Safe zone | All text within horizontal center 60% (x 451-1805 at 2x); left 20% entirely clear; thesis bottom at midline -- verified |
| Logo overlap | Bottom-left clear of critical content (logo overlays bottom-left on desktop and mobile) |
| Source file | `knowledge-base/product/design/brand/brand-linkedin-cover.pen` |
| Generated with | Pencil MCP (design + PNG export) |

### Bluesky

**Handle:** @soleur.bsky.social

- Developer-first audience, technical and builder-oriented tone. Bluesky's early adopter base skews heavily toward developers and open-source contributors.
- Full brand voice applies. Declarative, concrete, no hedging -- same energy as X/Twitter but adapted to Bluesky's thread culture.
- **Thread format:** Reply chains for multi-part content. Each post in a thread must stand alone as a complete thought.
- **300-character limit** (graphemes) per post -- enforced during generation, not as a post-hoc trim. More generous than X's 280 but still demands concision.
- AT Protocol / open-source credibility angle. Bluesky's community values decentralization and protocol-level thinking. Reference open-source, composability, and protocol design when relevant.
- No hashtags. Bluesky does not support hashtags as a native discovery feature. Do not use them.
- No emojis in standalone posts. Thread body posts may use one structural emoji (arrow, checkmark) if it aids scanning.
- Engagement guardrails: Bluesky's community is small and tightly knit with strong anti-bot sentiment. Start with organic, high-quality engagement. Avoid aggressive automated posting patterns that could trigger community backlash.
- Example post: "Company-as-a-Service: 60+ agents running every department from strategy to shipping. One founder makes decisions. The system executes."
- Example reply: "AT Protocol makes this possible -- open, composable, no API gatekeeping. Exactly the kind of infrastructure solo founders need."
- Example thread start: "The first billion-dollar solo company isn't science fiction. It's an engineering problem. Here's how we're solving it."

#### Engagement Guardrails

Same guardrails as X/Twitter apply (see above), with these Bluesky-specific additions:

**Bluesky-specific:**

- Maximum 5 replies per engagement session (smaller community, higher visibility per reply)
- No rapid-fire posting. Space posts at least 3 minutes apart. The small community notices automated patterns quickly.
- Engage authentically in AT Protocol and decentralization discussions -- this is native territory for Soleur's builder audience.
- **Tagging referenced entities.** When a post references a public tool, platform, company, or product by name, tag its official social handle (e.g., `@opencode` on X, or the verified AT Protocol handle on Bluesky) in the primary post. This increases visibility, invites engagement/quotes from the referenced party, and strengthens relationships. Only tag the official handle — verify it via the entity's official website or verified account before including. Do not tag competitor handles in comparison posts. If the handle cannot be verified, omit the tag rather than guessing. Include the official website URL when available.

### Hacker News

- Understated, technical tone. HN readers detect and punish marketing language instantly. Write like an engineer explaining to peers, not a brand talking to prospects.
- Show, don't tell. Lead with what the thing does and how it works. Never lead with why it's great.
- No superlatives ("revolutionary", "game-changing", "best-in-class"). No exclamation marks. No emojis.
- No marketing speak ("excited to share", "we're thrilled", "check it out"). State facts.
- Comments should add technical substance to the conversation. If the comment doesn't teach something or clarify a misconception, don't post it.
- Respect HN culture: be direct, cite sources, admit limitations, engage with criticism honestly.
- When discussing Soleur, focus on the technical architecture and specific capabilities, not positioning or branding.
- Example story title: "Soleur -- AI agents that run the non-engineering 70% of a solo founder's company"
- Blog posts are written for non-technical founders, so do not submit one here as-is. Submit its technical write-up (the pull request, architecture decision record, or README) instead, or skip HN for that post (see `### Blog`).
- Example comment reply: "The knowledge base is a git-tracked directory of markdown files. Agents read and write to it like a shared filesystem. No hosted vector DB -- markdown stays canonical, with an optional disposable local SQLite index for semantic lookup, and the founder reads and edits the source files directly."

### Website / Landing Page

- Full brand energy. This is where the ambition lives at maximum volume.
- Hero pattern: Badge (ALL CAPS, gold) > Headline (Cormorant Garamond, white) > Subheadline (Inter, secondary text) > CTA (gold gradient button).
- Section pattern: Label (ALL CAPS, gold, Inter 12px 600) > Title (Cormorant Garamond) > Description (Inter, secondary).
- Stats should feel monumental: large numbers, minimal labels.
- The footer tagline is always: "Designed, built, and shipped by Soleur -- using Soleur."
- Final CTA: "Ready to build at scale?" / "Your AI organization is ready. Are you?" / Start Building.

> **[2026-03-22 Business Validation Review]** When the web platform launches, the website CTA must shift from plugin installation to platform signup/login. The hero pattern, visual identity, and brand energy transfer directly -- the Solar Forge aesthetic is delivery-agnostic. The stats line ("60+ agents, 8 departments, 1 founder") remains valid. CTA copy candidates: "Start Building" (current, still works), "Open Your Dashboard", "Meet Your Organization." Do not reference CLI installation as the primary CTA in any new landing page content.

> **[2026-10-06 Homepage hero CTA test (#9579, #9588)]** Scope: the homepage hero only, as a time-boxed rollout rather than an experiment. The hero primary button is "Get the self-hosted version" (the self-hosted install section), with the hosted waitlist kept visible and labelled below it; the premise of the rule above (the hosted platform launching) has not occurred. Review date: 2026-11-03. Revert triggers: the hero waitlist-signup rate falls more than about 30 percent relative to the pre-change baseline without matching install activity; the alpha cohort mix drifts further from its goal of at least 3 of 10 non-Claude-Code founders; hero copy drifts toward developer register. This note does not license "install", "CLI" or "terminal" wording, and every new landing page remains bound by the rule above.

> **[2026-10-06 Homepage hero CTA test, bundled change (#9577, #9588)]** The homepage also gains a below-the-fold illustration section, "How a brief reaches the departments" (#9577), shipping inside the hero test window. It has no button and fires no event, so it cannot move the hero click events, but it adds a screen between the hero and the FAQ and is a candidate cause for scroll-based or waitlist-rate movement. The 2026-11-03 review compares hero click and waitlist signup rates in before and after windows around the section's ship date (recorded on #9588) and annotates the window; it does not restart it. The section is an illustration with sample data, not a depiction of the hosted product, until #9620 is decided.

<!-- Heading read by name by plugins/soleur/skills/content-writer/SKILL.md; pinned by plugins/soleur/test/blog-audience-contract.test.ts. -->
### Blog

The blog is written for the non-technical solo founder. Every post starts from a problem that founder has in running their company and shows what changes once it is solved. How Soleur solves it comes second.

- **Reader.** A solo founder who uses AI tools (ChatGPT, Notion) but does not code. Write in the General register (see `### Audience Voice Profiles`): explain, don't dumb down. Use the general thesis ("Running a company alone shouldn't mean doing everything alone"), not the engineering-problem thesis, and "your AI team" rather than agent or skill counts. A technical founder loses nothing reading the same post; the reverse is not true.
- **Before drafting, write the founder sentence.** Put it in your working notes, not in the post: "A solo founder has this problem: [the problem]. After reading, they can [the outcome]." If the sentence needs a technical term, or the problem is ours rather than theirs (a bug we fixed, a tool we built, an audit we ran), re-angle the story to the founder's problem underneath it. Our own story can illustrate that problem, but it is never the subject. In an unattended run, always re-angle; never skip or abort. In an interactive run, the author may instead send the story to GitHub or the changelog.
- **Open with their problem, in their words.** The title, SEO title, meta description and first paragraph name the founder's problem or the outcome, never the mechanism. The founder should recognize their own week in the first two sentences.
- **Outcome before mechanism.** Show what changes for the founder's company: time back, a decision kept, a mistake avoided. Say what the founder still decides and what Soleur does. Then explain the mechanism in plain sentences, only as far as the reader needs to trust the outcome. Section headings follow the same rule.
- **Jargon limits.** Nothing a reader sees (title, headings, body, FAQ answers) contains backticks or inline code, code blocks, terminal commands or flags, file paths, API names or system limits, internal skill, agent or command names (with or without the `soleur:` prefix), or issue or PR numbers (including the `#1234` shorthand). Define any other unavoidable term in the same sentence, using the General-register glossary. Test: a reader who has never opened a terminal can repeat each paragraph back.
- **Proof points.** Use numbers a founder cares about (hours back, departments covered, decisions kept), never engineering metrics (PR, issue, commit or test counts). Use only numbers from a real source you can check; never estimate hours saved. "It was looking at a quarter of our plan" beats "30 of 118 open issues."
- **Search.** Target the words a founder types when they have the problem ("how to handle contracts as a solo founder", "AI to run my marketing"), not developer queries ("Claude Code plugins", "MCP", "agentic engineering"). Comparison posts keep "Soleur vs X" or "X alternative" in the title and meta description, because that is the query, and name the founder's problem in the first paragraph.
- **Where technical detail goes.** The technical half of a story lives on GitHub (the pull request, the architecture decision record, or the README) or in the docs. The post may link it once, at the end, as a full URL behind plain words: "For the technical write-up, see [how we fixed it](<full GitHub URL>)." That URL is the only place a PR or issue number may appear. Do not add an inline technical appendix.
- **Call to action.** One next step a non-technical founder can take: try Soleur (the signup page) or read a related founder post. Never a terminal command or an install step.
- **Distribution.** Distribute as usual, each channel following its own note, except Hacker News: skip it, or submit the technical write-up there instead of the post (see `### Hacker News`).
- **Scope.** Applies to every new post. A refresh of an existing post updates facts only and keeps its title, slug, H1, meta description and target keywords; re-angling an existing post means writing a new one. Posts published before this note keep their register; do not rewrite, rename or redirect them to match.
- **Example opening.**
  - Don't: "Our own `product-roadmap next` saw 30 of 118 open issues and recommended the wrong phase."
  - Do: "You keep a list of everything your business needs. Somewhere in it are ideas you chose to park and ideas you forgot, and from the outside they look exactly the same."
