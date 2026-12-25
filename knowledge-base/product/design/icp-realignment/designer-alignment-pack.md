---
last_updated: 2026-12-25
last_reviewed: 2026-12-25
owner: CPO
issue: 13980
depends_on:
  - knowledge-base/marketing/brand-guide.md
  - knowledge-base/product/roadmap.md
  - knowledge-base/project/specs/archive/20261213-123015-feat-segment-b-icp-mvp-realignment/spec.md
---

# Designer Alignment Pack (`Soleur UX/UI Redesign`)

**Purpose:** Direct technical, product, legal, and brand answers to the external UX designer's open design questions (**Q4, Q7, Q9, Q10, Q11, Q16**), plus the recorded wireframe deviations from the Wave 2a/2b architecture and privacy review (`#13980`).

**Shared workspace delivery:** This file is the committed repo source of truth. The operator reviews its summary diff before posting into the external UX designer's shared Notion workspace.

---

## 1. Answers to Open Questions (Q4, Q7, Q9, Q10, Q11, Q16)

### Q4 — Service Boundaries & Escalation SLA

- **Coverage hours (partners 1–5 / beta):** Mon–Fri, CET business hours (not 24/7). All founder-facing copy uses: *"Watches your app and fixes what breaks, with your approval. During beta the Soleur team responds Mon–Fri, CET business hours."*
- **Human review during beta:** Every partner-mode Home screen carries the explicit beta review status: *"In addition to Soleur's AI review, your project is also being reviewed by the Soleur team."*
- **Written exclusions (surface clearly in Settings / Service Boundaries & onboarding):**
  - Unsupported stacks (partners 1–5 are TypeScript/JavaScript and Python web monoliths).
  - Regulated workloads excluded during beta (government, health/HIPAA, fintech/crypto).
  - Third-party provider outages (hosting, DNS, email, payment processors) outside Soleur's control.
  - Unauthorized direct edits made outside the approved GitHub PR workflow.
  - Waived conditional blockers (non-waivable safety gates cannot be waived).
- **Release safety UX vs. backend:** We adopt your **feature flags + fix-forward** founder UX strictly (no founder-facing staging URLs, preview links, or UI rollback buttons). Internally, backend CI immutable re-deploy and migration checks remain active as invisible safety nets.

### Q7 — Onboarding: Mandatory vs. Optional Connections

| Connection | Status at Onboarding | Why / Technical Constraint |
|---|---|---|
| **Founder-owned GitHub repository (read-only first)** | **Mandatory** | Required to run the initial read-only Production Readiness Checklist and build the repo's git-tracked knowledge base. Write scopes (via a new least-privilege customer-facing GitHub App in Wave 3) are only requested *after* Legal Gate A (signed partner agreement + Art. 28 DPA) and explicit founder go-live approval. |
| **Hosting / CI/CD (via tenant GitHub Actions + Environments)** | **Mandatory before production deploys** (optional during initial read-only assessment) | **CTO Ruling (`ADR-030` Approach A):** Soleur never stores customer cloud credentials (GCP/AWS/Azure/Hetzner/DO/Scaleway/OVH). Deploys happen strictly through merge to the default branch or an existing `workflow_dispatch` inside the founder's GitHub repo. |
| **Analytics, error tracking & uptime monitoring (Sentry, Plausible, Better Stack, etc.)** | **Optional during onboarding** | Helpful for post-launch monitoring, never a blocker for the initial read-only readiness assessment. Missing monitoring becomes a clear item in the Production Readiness Checklist. |

### Q9 — Task Cost/Time Estimates & Reservation-Aware Spend Ledger Data Contract

Every approval card (the 4 approval types: initial assessment scope, feature/bug fix plan, extra spend or delay, infrastructure spend/account creation) consumes the same structured estimate & budget contract:

```json
{
  "approval_id": "uuid",
  "category": "assessment_scope | change_plan | extra_spend_or_delay | infra_spend",
  "summary_what": "Plain-language description of the change",
  "summary_why": "Business/readiness reason",
  "risk_level": "low | medium | high",
  "blocks_go_live": true,
  "estimate": {
    "credits_min": 10,
    "credits_max": 18,
    "usd_equivalent_min": 25,
    "usd_equivalent_max": 45,
    "time_estimate_label": "~2–4 hours",
    "includes_human_review": true
  },
  "budget_snapshot": {
    "billing_mode": "soleur_managed | customer_byok",
    "billing_authority": "jikigai | customer_provider",
    "monthly_spend_limit_usd": 1000,
    "settled_spend_this_month_usd": 310,
    "in_flight_reserved_usd": 45,
    "remaining_before_pause_usd": 645,
    "exposure_status": "known | unknown",
    "would_exceed_limit": false
  }
}
```

- **Spend-limit & reservation rule:** Enforcement runs in an **internal reservation-aware credit/spend ledger** synced asynchronously to Stripe (Wave 3), because Stripe metered billing is asynchronous. The ledger enforces **pre-execution reservation + fail-closed stop-new-requests gating**: it cannot instantaneously abort an already-dispatched upstream inference turn mid-flight, and pauses starting new work whenever `would_exceed_limit === true` or `exposure_status === "unknown"` until the founder approves raising the limit or spend reconciles. Distinguish `soleur_managed` (`billing_authority: "jikigai"` — future Model 1, Wave 3 MSA/ToS v3 governs commercial settlement) from `customer_byok` (`billing_authority: "customer_provider"` — `estimate.credits_min` / `estimate.credits_max` are `null`, `usd_equivalent_*` are estimated upstream provider charges rather than Jikigai-billed credits, and the upstream model provider bills the customer directly for all usage on their key, including already-dispatched/in-flight turns and late-reported provider adjustments).
- **UI contract for `exposure_status: "unknown"`:** When `exposure_status === "unknown"`, `in_flight_reserved_usd`, `remaining_before_pause_usd`, and `would_exceed_limit` are `null` (and `settled_spend_this_month_usd` is `null` if ledger reads fail). Pause gating evaluates `exposure_status === "unknown" || would_exceed_limit === true`, and the UI **MUST render `—` ("Unknown — not $0") with a fail-closed pause banner**, never `$0` or the full monthly limit.
- **Unbillable retries (Model 1 vs. Customer-BYOK):** Under `soleur_managed` (Model 1), internal Soleur tooling-fault retry spend on Soleur-owned keys is tracked separately as Jikigai COGS and does not consume the founder's monthly budget bar. Under `customer_byok`, automatic upstream retries are forbidden in hosted OpenCode BYOK (any `attempts > 1` is treated as an internal reliability defect routed to CTO incident review + `UNKNOWN_EXPOSURE` reconciliation), and the customer's upstream provider remains billing authority for all dispatched usage.

### Q10 — Mobile Strategy & Approval Channels

- **V0.5 (partner mode) & V1 (Figma cutover):** **PWA-first** (mobile-first responsive Next.js web app installable on iOS/Android/desktop). Defer native/hybrid mobile apps until after pilot validation.
- **CTO Ruling on Slack/email approvals (2026-12-11 — binding security constraint):** **No 1-tap approval links in email or Slack.** Approvals are decided **only inside an authenticated web-app session** (user-session-bound, MFA AAL2 in Wave 3). Email, Slack, and web push notifications **notify and deep-link** straight to the specific approval card in `app.soleur.ai`. (Native/hybrid push quick-actions inside an authenticated session can be revisited post-pilot.)

### Q11 — Frontend Stack, Component Library & Brand Guide

- **App stack (`apps/web-platform/`):** Next.js 16 (App Router) + React + TypeScript + Tailwind CSS + existing primitives under `apps/web-platform/components/ui/`.
- **Canonical Brand Guide:** `knowledge-base/marketing/brand-guide.md` (updated 2026-12-12 for Segment B).
  - Keeps **Solar Forge (dark)** and **Solar Radiance (light)** tokens as the visual base.
  - Uses **Inter** app-wide for `app.soleur.ai` (`#3556`); **Cormorant Garamond** headlines are reserved for `soleur.ai` marketing surfaces.
  - Evolves cleanly toward your mobile-first, **WCAG 2.2 AA** direction (rounded cards in Figma V1, light/dark parity, higher-contrast secondary text on dark surfaces).
- **Design-tooling workflow (Reconciliation 2026-12-11):** Your **Figma V1** is the authoritative design system for the Wave 4 cutover (`6` founder destinations: `Home`, `CTO`, `Roadmap`, `To approve`, `Product`, `Settings`). Agents continue producing Pencil `.pen` wireframes for agent-built surfaces (`wg-ui-feature-requires-pen-wireframe` unchanged; Figma + `.pen` mirror).

### Q16 — Non-Regulated SaaS Mockup Scenario (Replacing Rundevoo)

- **Why replace Rundevoo:** Health/medical appointment data is **disqualified** under Segment B's regulated-data exclusion (government, health, fintech/crypto). Using a health app in public screenshots or Figma demos contradicts the eligibility filter on `/pricing/`.
- **Recommended replacement scenario (pending team final nod):** **"FieldPulse" (or "Quoteloom") — a B2B SaaS workflow tool for commercial HVAC / home-services teams or independent architects** managing project quotes, client approvals, and team schedules.
  - Completely non-regulated business data (no PHI, no PCI/fintech, no gov records).
  - Natural Segment B backstory: built as a TypeScript/Next.js + Supabase MVP with a freelancer or Lovable, 4 paying beta customers, approaching public launch, facing a first business customer's security questionnaire and broken onboarding flow.

---

## 2. Recorded Wireframe Deviations (Wave 2a/2b Engineering & Privacy Alignment)

The approved `.pen` wireframes under `knowledge-base/product/design/icp-realignment/` (`homepage-hero-ai-engineering-department.pen`, `design-partner-application.pen`) remain the visual blueprint, with eight recorded deviations from CTO Rulings 1–2, GDPR data minimization, Operator Decisions 1–4, OD-08 (`#14514`), and CMO/spec-flow review:

1. **Result pages use generic copy (no personal data in URLs):** `/apply/received/` and `/apply/not-a-fit/` are static Eleventy pages reached via HTTP 303 redirects with **no query parameters**. Wireframe placeholders like `"We'll reply to you@company.com"` and the product name become `"We'll reply to the email you gave us within 2 business days (Mon–Fri, CET)"`.
2. **Simplified `/apply/not-a-fit/` page (no second email form):** Because the main application form already includes the explicit, un-ticked beta-updates opt-in checkbox, `/apply/not-a-fit/` has **no second form** — it explains the regulated-data boundary, says *"If you ticked the box, check your inbox to confirm"*, links to the self-hosted CLI option, offers *"Picked Yes by mistake? Go back"*, and lists `hello@soleur.ai`.
3. **New `/apply/error/` page + inline not-a-fit state:** A plain HTML POST needs a static error destination (missing answer, rate limit, privacy browser stripping `Origin`, or temporary outage) listing common causes, `hello@soleur.ai`, and a link back to `/pricing/#apply`. With JS enabled, selecting `"Yes"` for regulated data shows an inline not-a-fit notice immediately (server still re-checks on submit).
4. **Expanded `/pricing/` left column:** Includes the plain-language 3-part commercial model paragraph (*"No public prices during beta. We agree scope and terms with you on a call, before any paid work."*), a short FAQ (matching `FAQPage` JSON-LD), and the `#existing-customers` line for legacy accounts.
5. **Copy refinements (Operator Decisions 1–4, CMO review, and 2026-12-12 CLO binding ruling in `signoffs.md`):**
   - Control line: `"You approve every change before it ships"` (was `"every feature"`, because fix plans also go through approvals). **CLO Conditions C1–C4:** Wave 2b copy must explain the PR/founder-repo approval mechanism without claiming unmeasured `A1`–`A12` runtime guarantees (C1) and scope `"ships"` clearly to production releases rather than local branch edits (C2); pre-Partner #1 requires GitHub branch protection for founder merge approval (C3) and French-law *obligation de moyens* framing in the Beta Agreement with no silent emergency-fix bypass (C4).
   - Hero sub-line: `soleur:legal:clo` (2026-12-12) **REJECTED** `"secures and runs"` and **APPROVED** `"an AI CTO that ships, fixes and maintains your SaaS"` (external French-counsel review in Wave 3). Note: `homepage-hero-ai-engineering-department.pen` must also be updated before Wave 2b build.
   - Uptime copy (Operator Decision 3): `"Watches your app and fixes what breaks, with your approval. During beta the Soleur team responds Mon–Fri, CET business hours."` Replaces both `"we keep it running"` in `homepage-hero-ai-engineering-department.pen` and `"We do: Keep your app online and get it launch-ready"` in `design-partner-application.pen`.
   - Received page: states 2-business-day reply time (Mon–Fri, CET), repeat submission OK, and production access requires a signed agreement first.
6. **Security nav link:** No standalone `/security/` page is built in Wave 2b; the `"Security"` nav/footer link points to the Service Boundaries & Security section anchor on `/ai-cto/`.
7. **Wave 2b follow-up wireframe updates (`#14090`, 2026-12-14 — operator-approved):**
   - **Homepage (`homepage-hero-ai-engineering-department.pen`):** Updated hero sub-line (`Option B`, 2026-12-14, further refined 2026-12-16 in Wave 3A-2 per founder decision) to `"The technical co-founder you never had to hire: an AI CTO and AI engineering team that help you ship, operate and maintain your SaaS. You approve every production release before it ships and keep everything you own."` and How it works H2 to `"Get access to an agentic software factory"` (replacing `"We operate the agentic software factory for you"` to align with French-law *obligation de moyens*; logged for Wave 3 external French-counsel confirmation). Added a centered primary `"Apply as a Beta Tester"` CTA button + `"What the AI CTO does, and what it never does →"` link directly below the 3 `"How it works"` steps (desktop & mobile), separated by a `1px` `#2A2A2A` divider from the quiet `#beta-updates` line below.
   - **Mobile skip link (`design-partner-application.pen`):** Added a mobile-only (`<= 960px`, hidden on desktop `> 960px`) full-width `"Skip to the application form ↓"` jump bar at the top of `<section id="apply">` (visible after `/pricing/#apply` anchor jumps) targeting `#apply-form-card` with `scroll-margin-top` to clear the `56px` fixed header.
   - **Regulated-data question first (`design-partner-application.pen`):** Moved `#apply-regulated` to an unnumbered `"Before you start"` inset gate card at the very top of `#apply-form` (above numbered groups 1–3) with an always-visible 1-line eligibility hint for no-JS visitors, moved `Your email` + unchecked `beta_updates_opt_in` into a shared contact block below Step 3, and updated `Application - Inline Not-a-Fit State (JS on)` (`17-application-inline-not-a-fit.png`) to show Steps 1–3 hidden & disabled while keeping email, unchecked Buttondown opt-in, `Jikigai SARL` Art. 13 privacy notice (`legal@jikigai.com`), and dynamic submit button visible. Corrected the two stale `Jikigai SAS` / `hello@soleur.ai` privacy footer strings in the `.pen` file to canonical `Jikigai SARL` / `legal@jikigai.com (subject "GDPR")`.
8. **OD-08 spend-limit & four-state accounting reconciliation (`#14514`, 2026-12-25 — operator-approved):** Retired unqualified spend-ceiling, zero-overage, pass-through-at-cost, and exact-billing copy across active `.pen` wireframes (`homepage-hero-ai-engineering-department.pen`, `design-partner-application.pen`, `partner-mode-home.pen`, `l5-runaway-guard-surfaces.pen`, `mobile-phase-3-tables-and-sheets.pen`, and `workflow-cost-breakdown.pen`). Replaced with stop-new-requests spending-limit phrasing (`"We pause new work at your monthly limit until you approve more"` / `"We never: Start new paid work past the monthly spending limit you set without your approval"`), explicit `settled + reserved` / `UNKNOWN != $0` accounting states, and corrected `l5-runaway-guard-surfaces.pen` Frames 03a/03c from stale rolling `24-hour` to live ADR-041 rolling `1-hour` limits.

---

## 3. Open Design Questions Carried Forward for Figma V1 (Wave 4)

1. **Status colors vs. brand gold:** Should wireframe status colors (green, amber, red, blue) become formal brand tokens? Amber (`medium risk`) is visually close to Solar Forge gold (`#C9A962`).
2. **Mobile application form length:** Evaluate a 3-step mobile wizard after ~30 `Apply Form Start` events (`#14003`; currently ~3,100px tall on mobile).
3. **Beta review banner post-decision state:** What should the banner display once the Soleur team has completed a review, and should it name the reviewer?
4. **Readiness checklist density at 390px:** Should `"Before you go live"` group go-live blockers into a collapsible section instead of sorting them flat at the top?
5. **`"Ask"` button on approval cards:** Should `"Ask"` open a CTO thread linked to that card or expand an inline question composer?
6. **`"Not a fit yet"` fallback link:** Confirm whether linking to the self-hosted BSL 1.1 CLI is the best fallback for non-technical founders with regulated data.
