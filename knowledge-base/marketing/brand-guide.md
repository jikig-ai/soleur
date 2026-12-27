---
last_updated: 2026-12-25
last_reviewed: 2026-12-25
review_cadence: quarterly
owner: CMO
depends_on:
  - knowledge-base/product/business-validation.md
---

# Soleur Brand Guide

## Identity

### Mission

Soleur gives non-technical founders and small teams an accountable **AI Engineering Department**, led by a persistent **AI CTO**, that takes over ongoing engineering of an existing SaaS product — making it safer to launch, delivering founder-approved improvements, verifying releases, and supporting scoped maintenance without hiring or managing an engineering team.

Our **Phase 2+ long-term vision** is the full **Company-as-a-Service (CaaS)** platform — expanding from engineering to every business department over one compounding, git-tracked knowledge base. Public messaging leads with the Segment B AI Engineering Department offer today; Company-as-a-Service stays framed explicitly as the Phase 2+ vision.

The name Soleur is a portmanteau of Solo and Solar — entrepreneur energy and light to better the world.

### Target Audience

**Primary beachhead (Segment B):** Non-technical solo founders and small teams (`≤5` people) with an existing SaaS product (pre-revenue or `≤$10K` MRR) who built an MVP with a freelancer, agency, or DIY AI tool (Lovable, Bolt, Cursor) and now need to get to production safely, fix what breaks, and ship ongoing features without hiring a full-time engineering team. Having an in-house developer or freelancer is not a disqualifier — some founders want an outside view and structured engineering delivery.

**Follow-up (Segment A):** Non-technical founders going from idea to MVP on a supported stack.

**Secondary (Self-hosted BSL 1.1 CLI):** Technical builders who want to self-host Soleur's multi-domain agent library inside terminal coding harnesses. Linked from the footer and GitHub only — never the primary commercial CTA.

### Who Is Soleur For?

| Segment | Description | Default channels |
|---------|-------------|-----------------|
| Non-technical founders & small teams (≤5) | Founders with an existing SaaS MVP who want an accountable AI Engineering Department without hiring engineers. **The primary beachhead (Segment B).** | Website (`soleur.ai`), Blog, LinkedIn, X/Twitter, angel/VC/incubator intros, onboarding content |
| Technical builders | Developers who code, use terminal AI harnesses, and want the self-hosted BSL 1.1 CLI library. **Secondary audience.** | GitHub, Discord, HN, docs (linked from site footer) |

The blog is written for non-technical founders by default (see `### Blog` under Channel Notes). Technical write-ups live on GitHub or in the docs, not on the blog. This reflects the 2026-09-25 routing decision (#8774) and aligns directly with the Segment B beachhead.

### Positioning

**Why this positioning:** Real founder and advisor interviews showed that non-technical founders with an existing SaaS feel acute, immediate engineering pain — launch anxiety, fragile freelancer/DIY codebases, security questionnaires, and broken releases — and are willing to talk about an accountable engineering partner today. Broad "Company-as-a-Service across 8 departments" positioning required too much category education and anchored Soleur against `$20–$49` consumer tools. Leading with **Your AI Engineering Department, led by a persistent AI CTO** matches the founder's immediate problem, preserves full founder control, and builds the bridge to the Phase 2+ multi-department vision.

**Primary positioning statement:** Soleur is **Your AI Engineering Department** — led by a persistent AI CTO that assesses your existing SaaS, builds a production-readiness roadmap, ships approved features and fixes, and monitors your app with human review during beta. You keep your code, cloud accounts, and approval over every change.

**Tagline (primary):** Your AI Engineering Department

**Hero sub-line:** The technical co-founder you never had to hire: an AI CTO and AI engineering team that help you ship, operate and maintain your SaaS. *(Updated 2026-12-16 by founder decision: shifted actor to `"help you ship, operate and maintain your SaaS"` and replaced `"We operate the agentic software factory for you"` with `"Get access to an agentic software factory"` to align with French-law obligation de moyens; logged for Wave 3 external French-counsel confirmation.)*

**Control line:** You approve every change before it ships. *(Conditionally approved by `soleur:legal:clo` 2026-12-12 in `signoffs.md`, subject to binding conditions C1–C4: (C1) Wave 2b public copy must explain the PR/founder-repo approval mechanism without implying unmeasured `A1`–`A12` runtime ledger rows as infallible guarantees; (C2) scope `"ships"` clearly to production releases rather than local branch edits; (C3) pre-Partner #1 GitHub branch protection requiring founder merge approval; (C4) Beta Agreement drafted under French-law obligation de moyens with no silent emergency-fix bypass.)*

**Phase 2+ vision tagline (vision pages only):** The Company-as-a-Service Platform — retained exclusively on `/vision/`, `/company-as-a-service/`, `/agents/`, and `/skills/` alongside an explicit Phase 2+ vision banner.

**Retired taglines (do not use in new copy):**

- ~~"Stop hiring. Start delegating."~~ — retired; too broad and tied to the old CaaS replacement pitch.
- ~~"Build a Billion-Dollar Company. Alone."~~ — retired from primary surfaces; mismatches Segment B small-team founders and reads as hype.
- ~~"One platform. 8 departments."~~ / ~~"60+ agents across 8 departments"~~ — retired from homepage and primary Segment B copy.

## Founder

- **Founder & CEO:** Jean Deruelle
- **Core Team:** Core team of 4 engineers and builders (led by Jean Deruelle) plus advisors
- **Company:** Jikigai (legal entity, France), operating Soleur (product)

Use this section as the authoritative source when any skill or agent needs to attribute content, generate About pages, produce author schema, or write LinkedIn Personal posts in the founder's voice. Never describe Soleur as a "one-person company" or "built by one founder" on current product surfaces — represent the core team of 4 plus advisors accurately. Never infer names from org slugs or GitHub handles.

## Voice

### Brand Voice

Grounded, reassuring, concrete, and precise. We speak like a seasoned CTO who respects a non-technical founder's intelligence and never oversells. Confident without hype, honest about boundaries, and explicit about what the founder controls.

**Core adjectives:** Grounded. Accountable. Clear. Concrete. Honest.

### Tone Spectrum

| Context | Tone | Example |
|---------|------|---------|
| Marketing / Hero | Clear, reassuring, concrete — capability paired with control | "Your AI Engineering Department. You approve every change before it ships." |
| Product / Beta updates | Concrete, honest about scope | "Your AI CTO reviews the codebase, flags go-live blockers, and estimates cost before writing code." |
| Technical docs (self-hosted BSL 1.1) | Clear, precise, no fluff | "The compound skill chains two agents sequentially." |
| Community / Discord | Direct, collaborative, grounded | "Shipped. Try it and tell us what breaks." |
| Error messages | Honest, actionable | "We couldn't save your application. Check for missing answers or email `hello@soleur.ai`." |
| Non-technical founders (Blog / Sales) | Plain language, outcome-focused, zero jargon | "Before your first customer signs on, you need to know what could break — and what it costs to fix." |

### Claim-Plus-Control Rule & Banned Claims

**Claim-plus-control rule (mandatory on every Segment B surface):** Every capability claim must sit next to the control that governs it:

- Ships features and fixes → **You approve every change before it ships** *(scoped per CLO 2026-12-12 conditions C1–C2 to production releases via founder PR/repo merge approval — never framed as an unmeasured runtime guarantee)*.
- Managed execution → **Upfront plain-language estimates and a founder-set monthly spending limit — Soleur pauses starting new work at your limit until you approve more (work already running still finishes, and any external model or cloud provider accounts you connect stay under each provider's own billing and spend limits).**
- AI CTO + specialized engineering agents → **Human review by the Soleur team during beta.**
- Takes over ongoing engineering → **You keep full ownership of your code, GitHub repo, cloud accounts, and domains.**
- Watches your app and fixes what breaks → **Mon–Fri, CET business-hours response during beta.**

**Always-banned claims (never use on any surface, including Phase 2+ vision pages; enforced unconditionally by Guard 1, with the OD-08 financial-claim rules also enforced repo-wide by the OD-08 census guard):**

- `"fully autonomous"` — Soleur is founder-approved and human-reviewed during beta.
- `"24/7"` — beta escalation is Mon–Fri, CET business hours (negated mentions like *"in business hours, not 24/7"* are permitted).
- `"replace your CTO"` — position as *"the technical co-founder you never had to hire"* or *"your AI Engineering Department"*, not replacing a human executive.
- `"automatic rollback"` — Soleur uses feature flags and fix-forward in founder UX; backend safety nets are not promised as founder-facing automatic rollback.
- Compliance certifications (`"SOC 2 certified"`, `"ISO 27001"`, `"HIPAA compliant"`, `"GDPR certified"`) — Soleur identifies technical readiness gaps and never certifies legal or regulatory compliance.
- Uncontrolled absolute verbs (`"secures your SaaS"`, `"runs your company"` / `"runs your SaaS"`) — use founder-directed assistance verbs (`"help you ship, operate and maintain your SaaS"`, paired to founder release approval and Mon–Fri CET business-hours boundaries and logged for Wave 3 French-counsel confirmation).
- Public prices (`$49`, `$149`, `$499`, `$95,000/mo`, `"founder pricing"`) — no public prices during beta; commercial terms are agreed per partner.
- Never promise unqualified hard-cap or zero-overage guarantees (`"hard cap"`, `"hard monthly cap"`, `"hard spend cap"`, `"hard spending cap"`, `"never above the monthly limit"`, `"no automatic overage"`, or `"no surprise overage"` for metered or BYOK/external-provider execution) — Soleur pauses starting new work at the founder-set monthly limit until the founder approves more, but cannot guarantee an atomic mid-flight cutoff or cap charges billed directly by external model/cloud providers. Always pair spending-limit claims with the boundary (new work pauses; work already running still finishes; external provider accounts follow that provider's own billing and spend limits).
- Never promise execution-cutoff or billing-precision overclaims (`"stops in-flight billing within one turn"`, `"no middle layer"`, or `"match to the cent"` on hosted flows) — hosted orchestration sits between user intent and upstream model providers, running requests finish before a pause takes effect, and external provider metering/rounding is authoritative on direct or BYOK provider bills.

**Segment B positioning claims (never use outside explicitly badged Phase 2+ vision pages; enforced by Guard 1 in Wave 2b):**

- Legacy CaaS primary copy on non-vision pages: `"billion-dollar"`, `"Stop hiring"`, `"8 departments"`, `"60+ agents"`, `"Company-as-a-Service"` presented as the current beta offer.

### Do's and Don'ts

**Do:**

- Pair every capability claim with its concrete control (approvals, monthly spending limit that pauses new work with the running-work/provider-billing boundary, human review during beta, founder ownership)
- Use honest scoping words when boundaries matter (`"during beta"`, `"within agreed service boundaries"`, `"Mon–Fri, CET business hours"`, `"on supported stacks"`) — accuracy beats bravado
- Frame the founder as the owner and decision-maker, Soleur as the accountable engineering department
- Use `"Beta Tester"` on public CTAs and application copy (`"Apply as a Beta Tester"`); keep `"design partner"` as the internal term for the first 3–5 hand-picked accounts
- When referencing a public tool, platform, company, or product by name in marketing content, include its official website URL and/or verified social media handle if available. Verify handles via the entity's official website or verified account — never guess. Do not include handles for competitors in comparison posts
- Write `"we"` when speaking as Soleur, `"you"` when addressing the founder
- Keep sentences short, plain, and jargon-free for non-technical founders

> **No agent counts on the homepage or primary Segment B pages.** Do not put `"60+ agents"`, `"60+ skills"`, or exact agent counts on the homepage, `/pricing/`, `/ai-cto/`, or Segment B sales copy — non-technical founders buy accountable engineering outcomes, not agent headcount. On the secondary Phase 2+ vision and developer catalog pages (`/agents/`, `/skills/`, `/getting-started/`), use soft floors (`"60+ agents"`, `"60+ skills"`) in static prose and never hardcode exact counts that drift (`marketing-content-drift.test.ts` Test 1).

**Don't:**

- Say `"AI-powered"` or `"leverage AI"` — redundant
- Use `"just"` or `"simply"` to minimize complex engineering work
- Say `"assistant"` or `"copilot"` — Soleur is an AI Engineering Department, not a code-completion helper
- Use startup hype (`"disrupt"`, `"synergy"`, `"move the needle"`, `"world's first"`, `"billion-dollar"`)
- Make unbacked autonomy, uptime, security, or compliance promises (see **Banned claims** above)
- Use `"terminal-first"` or `"CLI-native"` as a primary positioning asset
- Call the hosted product a `"plugin"` or `"tool"` in public-facing Segment B copy. **Exception:** `"plugin"` is permitted for the self-hosted BSL 1.1 CLI library (footer/GitHub links, `/getting-started/`, `/claude-code-plugins/`, literal CLI install commands, and legal documents where `"Plugin"` is a defined term)
- Use `"agentic software factory"` in the homepage hero or first-contact sales headlines — Segment B founders do not search for that phrase. **Exception:** `"agentic software factory"` is permitted for search/explanatory framing in the How it works section heading (`"Get access to an agentic software factory"`) and methodology articles
- Assert a competitor's revenue, ARR, or customer count as fact in published copy [added 2026-07-20, per #6768]. Cite verifiable signals instead (funding rounds, headcount, public pricing), or attribute vendor-reported metrics explicitly. Applies to rendered copy **and** JSON-LD / meta tags
- Use emojis in formal marketing copy (sparingly acceptable in Discord)

### Audience Voice Profiles

Two registers share the same brand identity (grounded, accountable, clear). They differ in vocabulary, explanation depth, and proof points.

**Technical register** (default for GitHub, Discord, HN, self-hosted BSL 1.1 docs):

- Use engineering terms, architecture references, and BSL 1.1 CLI details directly
- Proof points: git-tracked knowledge base, tenant-owned GitHub Actions + Environments (`ADR-030`), multi-specialist review gates, local semantic recall (`ADR-337`)
- Assume the reader understands repos, PRs, CI/CD, and agent harnesses — be direct and factual

**General register** (default for the blog, website, LinkedIn, X/Twitter, Segment B sales & onboarding content):

- Plain language — zero unexplained technical jargon; define any unavoidable term in the same sentence
- Proof points: readiness checklist before launch, cost/time/risk estimate before work starts, founder-set monthly spending limit (new work pauses at your limit until you approve more; running work finishes and connected provider accounts follow their own billing limits), human review during beta, you keep your code and cloud accounts
- Use business terms: `"your AI Engineering Department"` or `"your AI CTO"` instead of `"agents"`, `"your product's engineering memory"` instead of `"compounding knowledge base"`, `"go-live safety checklist"` instead of `"CI/CD & security audit"`
- Key term glossary for inline definitions:
  - **AI CTO** = "your dedicated technical lead that turns business priorities into scoped engineering plans and explains every risk and cost in plain language"
  - **Knowledge base / engineering memory** = "the written record of your architecture, past decisions, and fixes — stored in your own repository so nothing is lost between tasks"
  - **Approval card** = "the plain-language summary of what will change, why, estimated cost, time, and risk that you approve before work ships"
  - **Feature flag** = "a switch that lets new changes be turned on safely or turned off immediately without breaking live users"
- "Explain, don't dumb down" — treat the founder as a sharp business owner who should not have to become an engineer to ship reliable software

### Value Proposition Framings

**Primary framing (Segment B beachhead):** `"Your AI Engineering Department"`

- Use: Homepage hero, `/pricing/` (Beta Tester application), `/ai-cto/`, outbound introductions
- Pitch: "You built an MVP. Now you need to launch it safely, fix what breaks, and keep shipping — without hiring an agency or full-time engineering team. Soleur gives you a persistent AI CTO that assesses your codebase, plans every change with a cost and time estimate, and ships only what you approve."
- Control pair: "You approve every production release before it ships. You set a monthly spending limit — we pause starting new work at your limit until you approve more (work already running still finishes, and your own provider accounts bill under their own limits). You keep your code and cloud accounts. Human engineers review the work during beta."

**Memory-continuity variant:** `"An AI CTO that remembers your product"`

- Use: Follow-up messaging, `/ai-cto/`, comparison against freelancers and DIY chat tools
- Pitch: "Freelancers rotate and chat tools start blank every morning. Your AI CTO keeps a permanent engineering record in your own GitHub repository — architecture, past bugs, security checks, and every decision you approved."

**Phase 2+ vision framing (vision pages only):** `"Company-as-a-Service"` — retained strictly on `/vision/`, `/company-as-a-service/`, `/agents/`, and `/skills/` with an explicit Phase 2+ banner explaining that today's product starts with the AI Engineering Department.

### Example Phrases

**Hero & product descriptions:**

- "Your AI Engineering Department."
- "The technical co-founder you never had to hire: an AI CTO and AI engineering team that help you ship, operate and maintain your SaaS."
- "You approve every change before it ships."
- "Watches your app and fixes what breaks, with your approval. During beta the Soleur team responds Mon–Fri, CET business hours."
- "No public prices during beta. We agree scope and terms with you on a call, before any paid work."
- "You set a monthly spending limit. We pause starting new work at your limit until you approve more — work already running still finishes, and any provider accounts you connect stay under each provider's own billing and spend limits."

**Community replies:**

- "Shipped. Let us know what breaks."
- "Good catch. Fix is in, deploying now."
- "That's the right instinct. Here's how to wire it up."

**Error / system messages:**

- "We couldn't save your application. Check that every required answer is filled in, or email `hello@soleur.ai`."
- "Knowledge base updated. Architecture notes and readiness checklist refreshed."

## Visual Direction

### Color Palette

The visual identity follows the **Solar Forge** direction: clarity and craft shaped by founder judgment. Two formally-approved palettes ship together: **Solar Forge** (dark, default) and **Solar Radiance** (light, forge at dawn). As the external UX designer's Figma V1 design system rolls out (Wave 4), the palette evolves toward cleaner, mobile-first **WCAG 2.2 AA** compliance with light/dark parity, rounded cards in the web app, and higher-contrast secondary text while keeping the dark + gold Solar Forge DNA. The system theme toggle picks between palettes; never invert tokens at runtime.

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
| Text Secondary | `#848484` | Subheadlines, descriptions *(WCAG AA contrast improvement planned in Figma V1)* |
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
| `--border-default` | `#D8C9A6` | `oklch(0.835 0.045 88)` | Subtle dividers, card borders. Decorative -- exempt from WCAG 1.4.11. |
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

`--border-emphasized` on `--bg-surface-2` is 2.74:1 (below 3:1). Mitigation: pair with a 2px stroke or `--accent-gold-fg` accent when the border is the sole state indicator.

### Typography

Scope-aware typography: the **marketing surface** (`plugins/soleur/docs/**`, social banners, landing pages) leads with Cormorant Garamond headlines; the **web-platform app** (`apps/web-platform/**`) uses Inter app-wide for headlines and body to match a clean, mobile-first founder interface (#3556).

| Role | Font | Weight | Notes |
|------|------|--------|-------|
| Headlines (marketing site, banners, landing) | Cormorant Garamond | 500 | Serif -- distinguishes Soleur from generic developer tools |
| Headlines (web-platform app) | Inter | 500-600 | Clean founder-first UI; sans-only by design (#3556) |
| UI / Body | Inter | 400-600 | Clean, legible, industry standard |
| Data / Code | JetBrains Mono | 400 | Monospace for technical docs and developer surfaces |
| Section Labels | Inter | 600 | 12px, letterSpacing 3, gold color, ALL CAPS |
| Logo Wordmark | Inter | 500 | letterSpacing 4, spaced-out "SOLEUR" |

### Style

- **Metaphor (dark / Solar Forge):** Crafted engineering under founder judgment. Warm gold against dark obsidian.
- **Metaphor (light / Solar Radiance):** Forge at dawn. Warm cream parchment (`#FBF7EE`) with bronzed gold accents (`#9C7A2E`).
- **Corners:** Marketing site uses sharp architectural geometry; Figma V1 web app adopts soft rounded cards for warmer mobile-first usability while preserving Solar Forge tokens.
- **Logo:** Gold Circle -- a circular gold stroke containing a serif "S", paired with the spaced-out "SOLEUR" wordmark.
- **Imagery:** Minimal, structural, authentic UI previews. No stock photos of people shaking hands.
- **Motion:** Subtle, purposeful. No bouncing or playful animations.
- **Density:** Generous whitespace. Let the content breathe on both desktop and mobile viewports.

## Channel Notes

### Discord

- Tone shifts slightly casual while staying grounded and builder-to-builder.
- Emojis are acceptable sparingly -- prefer structural ones (arrows, checkmarks) over decorative ones.
- Keep messages concise. If it needs a wall of text, link to docs instead.
- Engage with the community as equals building reliable software.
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
- Issue responses: acknowledge, explain, resolve.
- README and public-facing repo content state the Segment B AI Engineering Department product first, and document the BSL 1.1 self-hosted CLI clearly for developers.
- Use "Soleur" (capitalized) consistently, never "soleur" in prose.

### X/Twitter

**Handle:** [@soleur_ai](https://x.com/soleur_ai)

- Grounded, concrete brand voice. Lead with a real Segment B founder problem (getting an MVP to production, fixing a fragile freelancer or DIY codebase, understanding risk before launch).
- **Thread format:** Hook tweet (standalone value, no "thread" announcement) > Numbered body tweets (2/ 3/ 4/) > Final tweet with article link and one-line CTA.
- **280-character limit** is enforced per tweet during generation, not as a post-hoc trim.
- Hook-first: the first tweet must deliver a complete, useful idea. No "I just wrote about..." openers.
- Links go in the final tweet only. No hashtags in body tweets; at most one or two relevant hashtags in the final tweet (e.g., `#SaaS`, `#buildinpublic`).
- No emojis in hook tweets. Body tweets may use one structural emoji (arrow, checkmark) if it aids scanning.
- Always pair capability claims with their control (founder approval before production releases, monthly spending limit that pauses new work, human review during beta). Never promise banned claims (`"fully autonomous"`, `"24/7"`, `"replace your CTO"`, unqualified `"hard cap"` / `"no automatic overage"`, `"billion-dollar"`, `"Stop hiring"`).
- **Tagging referenced entities.** Only tag verified official handles; never tag competitors in comparison posts.

#### Ship Tweets (feature-launch)

Voice guidance for the `feature-tweet` skill — a feature **just shipped to production** announced as a draft short-form post:

- **Shape:** a single tweet (hook only) OR a numbered thread of **at most 3** tweets (`2/`, `3/`).
- **Present-tense "just shipped X."** State what is live now — no future tense, no hype.
- **Lead in General register** (plain language, founder outcome first).
- **Benefit, not implementation.** No file names, no architecture internals, no naked unverified numbers.
- Inherits all `### X/Twitter` rules above (280-char/tweet, hook-first, links in final tweet only, no body hashtags, banned-claims list respected).

#### Engagement Guardrails

These guardrails apply in both automatic mode (fetch-mentions) and manual mode. The human reviewer is the enforcement mechanism.

**Topics to avoid:**

- Political, partisan, or religiously divisive topics
- Competitor criticism or comparisons -- state what Soleur does, never what others lack
- Unverified claims, pricing commitments, or roadmap date promises
- Anything requiring legal review (compliance certifications, SLA guarantees beyond business hours)
- Trending hashtags or memes with unclear associations

**When to skip a mention:**

- Abusive, harassing, or spam content
- Off-topic mentions with no connection to SaaS founders, AI engineering, or Soleur
- Rage-bait or provocative threads; likely bot accounts; retweets/quote-tweets that need no reply
- Accounts whose content creates brand association risk

**Reply cadence & tone:**

- Maximum 10 replies per session; minimum 2-minute gap; one reply per thread; default to skipping when unsure
- Match register, never argue, credit insights directly, avoid templated wording

#### Profile Banner

- File: `plugins/soleur/docs/images/x-banner-1500x500.png` (1500x500px; refreshed for Segment B: `"Your AI Engineering Department."` / `"An AI CTO and AI engineering team that help you ship, operate and maintain your SaaS"`).

### LinkedIn Personal

- First-person founder voice (Jean Deruelle) sharing honest lessons from building Soleur and taking non-technical founders' SaaS products from MVP to production.
- Grounded, substantive, measured — no hype, no buzzwords, no "Excited to share..." openers.
- Aim for ~1,300 characters (max 3,000); front-load the hook; include article links naturally in context; 1–2 hashtags max (`#SaaS`, `#buildinpublic`, `#founders`).
- Tuesday–Thursday mornings perform best. Respect the banned-claims list and claim-plus-control rule on every post.

### LinkedIn Company Page

- Official third-person company voice for product updates, readiness guides, and milestone announcements.
- ~1,300 chars optimal, 3,000 max; 1–2 hashtags max.
- Cross-reference `### LinkedIn Personal` and `### X/Twitter` for cadence, skip rules, and banned-claims guardrails.
- Cover file: `plugins/soleur/docs/images/linkedin-cover-1128x191.png` (2256x382px 2x Retina for 1128x191px LinkedIn Company cover; refreshed for Segment B alongside the X banner: `"Your AI Engineering Department."` / `"An AI CTO and AI engineering team that help you ship, operate and maintain your SaaS"`).

### Bluesky

**Handle:** `@soleur.bsky.social`

- Builder-oriented, grounded tone; 300-grapheme limit per post; no hashtags; no emojis in standalone posts; max 5 replies per session spaced at least 3 minutes apart.
- Focus on real engineering craft, git-tracked institutional memory, and verifiable controls rather than hype. Respect banned claims and entity-tagging rules.

### Hacker News

- Understated, factual technical tone. Show, don't tell. Zero superlatives, zero exclamation marks, zero marketing speak.
- Blog posts are written for non-technical founders, so do not submit one here as-is. Submit the underlying technical write-up (PR, ADR, or README) instead, or skip HN for that post (see `### Blog`).

### Website / Landing Page

- Lead with **Segment B: Your AI Engineering Department** on `/`, `/pricing/` (Beta Tester application), `/ai-cto/`, and `/about/`.
- **Hero pattern (Wave 2b / Wave 3A-2):** Headline (`"Your AI Engineering Department"`) > Sub-line (`"The technical co-founder you never had to hire: an AI CTO and AI engineering team that help you ship, operate and maintain your SaaS."`) > Control line (`"You approve every change before it ships"`) > Primary CTA (`"Apply as a Beta Tester"` → `/pricing/#apply`) + secondary scroll link (`"How it works"`). No audience-filter label and no sample approval card in the hero.
- **How it works:** Uses `"Get access to an agentic software factory"` (the sole approved search-oriented placement of `"agentic software factory"`), paired with business-hours escalation copy: `"Watches your app and fixes what breaks, with your approval. During beta the Soleur team responds Mon–Fri, CET business hours."`
- **Pricing (`/pricing/`):** No public prices during beta. Describes the three-part commercial model in plain words (monthly AI CTO plan, approval-gated metered execution with a founder-set monthly spending limit that pauses new work while work already running finishes, and 100% direct founder-owned third-party infrastructure and provider accounts billed under each provider's own limits with zero pass-through billing) and hosts the Beta Tester application form plus an `#existing-customers` line for existing accounts.
- **Phase 2+ vision pages (`/vision/`, `/company-as-a-service/`, `/agents/`, `/skills/`):** Keep existing URLs and H1s; display a Phase 2+ long-term vision banner linking to `/ai-cto/`.
- **Self-hosted CLI (`/getting-started/`, `/claude-code-plugins/`):** Demoted to footer (`"Developers: self-hosted plugin docs"`) and GitHub; accurate BSL 1.1 license.
- **No public prices, no agent counts on homepage, no banned claims.**

<!-- Heading read by name by plugins/soleur/skills/content-writer/SKILL.md; pinned by plugins/soleur/test/blog-audience-contract.test.ts. -->
### Blog

The blog is written for the non-technical SaaS founder (Segment B beachhead). Every post starts from a concrete problem that founder faces taking an existing SaaS from MVP to production — getting ready to launch, dealing with a departed freelancer or fragile DIY codebase, handling security questionnaires, controlling engineering spend, or keeping the app reliable — and shows what changes once it is solved. How Soleur solves it comes second.

- **Reader.** A non-technical founder or small team (`≤5` people) running an existing SaaS product who uses everyday AI tools but does not want to manage code or engineers. Write in the General register (see `### Audience Voice Profiles`): explain, don't dumb down. Pair every capability with its control (founder approval before production releases, monthly spending limit that pauses new work with the running-work/provider-billing boundary, human review during beta, ownership retained). Never use agent counts, skill counts, or legacy CaaS slogans (`"Stop hiring"`, `"billion-dollar"`, `"8 departments"`). A technical founder loses nothing reading the same post; the reverse is not true.
- **Before drafting, write the founder sentence.** Put it in your working notes, not in the post: "A SaaS founder has this problem: [the problem]. After reading, they can [the outcome]." If the sentence needs a technical term, or the problem is ours rather than theirs (a bug we fixed, a tool we built, an audit we ran), re-angle the story to the founder's problem underneath it. Our own story can illustrate that problem, but it is never the subject. In an unattended run, always re-angle; never skip or abort. In an interactive run, the author may instead send the story to GitHub or the changelog.
- **Open with their problem, in their words.** The title, SEO title, meta description and first paragraph name the founder's problem or the outcome, never the mechanism. The founder should recognize their own week in the first two sentences.
- **Outcome before mechanism.** Show what changes for the founder's product: a blocker caught before launch, a budget tracked against a monthly spending limit, a bug fixed without losing a week to a contractor search. Say what the founder still decides and what Soleur does. Then explain the mechanism in plain sentences, only as far as the reader needs to trust the outcome. Section headings follow the same rule.
- **Jargon limits.** Nothing a reader sees (title, headings, body, FAQ answers) contains backticks or inline code, code blocks, terminal commands or flags, file paths, API names or system limits, internal skill, agent or command names (with or without the `soleur:` prefix), or issue or PR numbers (including the `#1234` shorthand). Define any other unavoidable term in the same sentence, using the General-register glossary. Test: a reader who has never opened a terminal can repeat each paragraph back.
- **Proof points.** Use concrete outcomes a founder cares about (go-live blockers found, upfront cost estimates approved, monthly spending limits respected on new work, changes approved before release), never engineering vanity metrics (PR, issue, commit, agent, or test counts). Use only numbers from a real source you can check; never estimate hours saved or quote unverified competitor revenue.
- **Search.** Target the words a Segment B founder actually types when they have the problem (`"technical cofounder for my SaaS"`, `"fractional CTO alternative"`, `"maintain my Lovable app"`, `"freelancer left my SaaS codebase"`, `"production readiness checklist for SaaS"`), not developer queries (`"Claude Code plugins"`, `"MCP"`, `"agentic engineering"`). Comparison posts keep `"Soleur vs X"` or `"X alternative"` in the title and meta description, because that is the query, and name the founder's problem in the first paragraph.
- **Where technical detail goes.** The technical half of a story lives on GitHub (the pull request, the architecture decision record, or the README) or in the docs. The post may link it once, at the end, as a full URL behind plain words: "For the technical write-up, see [how we fixed it](<full GitHub URL>)." That URL is the only place a PR or issue number may appear. Do not add an inline technical appendix.
- **Call to action.** One next step a non-technical founder can take: apply as a Beta Tester (`/pricing/#apply`) or read a related founder post. Never a terminal command, an install step, or a dollar price.
- **Distribution.** Distribute as usual, each channel following its own note, except Hacker News: skip it, or submit the technical write-up there instead of the post (see `### Hacker News`).
- **Scope.** Applies to every new post. A refresh of an existing post updates facts only and keeps its title, slug, H1, meta description and target keywords; re-angling an existing post means writing a new one. Posts published before this note keep their register as dated records; do not rewrite, rename or redirect them to match.
- **Example opening.**
  - Don't: "Our own `product-roadmap next` saw 30 of 118 open issues and recommended the wrong phase."
  - Do: "Your freelancer finished the prototype and moved on. Now your first paying customer is asking when you launch, and nobody can tell you what will break if you turn it on."
