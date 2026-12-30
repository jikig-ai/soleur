---
last_updated: 2026-12-29
last_reviewed: 2026-12-25
review_cadence: weekly
owner: CPO
depends_on:
  - knowledge-base/product/business-validation.md
  - knowledge-base/product/competitive-intelligence.md
  - knowledge-base/product/pricing-strategy.md
---

# Product Roadmap: Soleur Cloud Platform

## Strategic Context

**2026-12-12 Segment B Beachhead Realignment (`#13980`):** Following beta-tester and advisor interviews, Soleur's primary beachhead shifts from broad 8-department Company-as-a-Service to **Segment B: Your AI Engineering Department, led by a persistent AI CTO**, taking over ongoing engineering of existing SaaS MVPs for non-technical founders and small teams (`≤5` people, pre-revenue or `≤$10K` MRR). The 8-department **Company-as-a-Service** platform remains our explicit **Phase 2+ long-term vision**, and **Segment A (Idea → MVP)** is the follow-up segment. The self-hosted **BSL 1.1** CLI plugin stays available for technical builders via footer/GitHub links, not as the primary commercial funnel. Soleur is built and operated by a **core team of 4 plus advisors**.

### Program Governance (Reconciliation 2026-12-11)

- **Soft freeze:** No new off-ICP engineering work starts (multi-harness adapters, team workspaces, CaaS-vision skills such as CRM, email triage, invoice, marketing, and community, or the multi-host cutover beyond its current rung). In-flight work finishes cleanly.
  - **Named soft-freeze exception (2026-12-21, [#14404](https://github.com/jikig-ai/soleur/issues/14404)):** Hosted OpenCode OpenRouter onboarding is an explicit CPO-owned / CTO-co-owned (`priority/p1-high`) exception linked to `#13980` covering phased flag-off synthetic qualification (`PR B`), shared broker/ledger contracts (`PR C`), and a time-bounded 30-day customer-BYOK design-partner exception (`PR D`, up to 3 non-EU Segment B partners). Soleur-managed execution (Model 1) remains separately gated (`D9`/`D10-RQ`/`D10-IMP`) on Day-30 evidence and 5-party approval; public financial-claim remediation is tracked separately in [#14514](https://github.com/jikig-ai/soleur/issues/14514).
  - **Named soft-freeze exception (2026-12-28, [#14819](https://github.com/jikig-ai/soleur/issues/14819) / PR [#14815](https://github.com/jikig-ai/soleur/pull/14815), follow-up [#14821](https://github.com/jikig-ai/soleur/issues/14821)):** Native Mistral Vibe (`v3.2.9+`, Agent Plugins 1.0) local CLI harness adapter is an explicit operator-approved, CTO-owned (`priority/p3-low`, secondary local CLI surface off the Phase 4 Segment B critical path, tracked in Post-MVP / Later `L47`) exception linked to `#13980`. PR `#14815` merged dark on 2026-12-28 (`ADR-359` `adopting`, superseding `#9650` and decoupled from `#9648`) with **zero public support claims** and **zero Jikigai-billed Mistral credentials or runs** (`#14491` D10). Public install docs and dev-channel announcement remain gated in [#14821](https://github.com/jikig-ai/soleur/issues/14821) on live operator-keyed `SHAPE-NOTE.md` §7.1.6 capture (reproducing substituted §7.1.2/§7.1.3 points), `ADR-359` flipping to `accepted`, `soleur:legal:clo` copy sign-off, and supported-tool list alignment with [#11833](https://github.com/jikig-ai/soleur/issues/11833) (`L36`).
- **Linear plans, GitHub executes (`#14004`):** Linear holds team-facing epics and cycles; GitHub issues stay the execution unit for agents and PR automation, linked from Linear; `roadmap.md` summarizes Linear milestones and GitHub Phase state.
- **Marquee-customer track parked:** `$10K–$100K/mo` enterprise marquee deals are parked as a strategic risk and re-evaluated after the Jan–Feb 2027 funding decision or once 3 true Segment B design partners pass the acceptance test.
- **Design tooling (Figma + `.pen` mirror):** The external UX designer's Figma is the design-system source for the Wave 4 V1 cutover; agents continue producing `.pen` wireframes for agent-built surfaces (`wg-ui-feature-requires-pen-wireframe` unchanged).
- **Deploy substrate (`ADR-030` Approach A):** Partners 1–5 deploy exclusively via tenant-owned GitHub Actions + Environments (zero stored customer cloud credentials) on TypeScript/JavaScript and Python web monoliths; founder UX uses feature flags + fix-forward while backend CI/migration safety stays internal.

### Strategic Themes

| # | Theme | Rationale |
|---|---|---|
| **T1** | **Prove Segment B Takeover (Waves 0–2)** | Align canonical KB and `soleur.ai` to Segment B, remove `$49/$149/$499` BYOK tiers, ship `/api/apply` Beta Tester intake, and ship partner-mode in `app.soleur.ai` (`FR2b`) as the bridge to Figma V1. |
| **T2** | **Clear Legal, Trust & Spend Gates (Wave 3)** | Legal **Gate A** before any design partner touches production (signed partner agreement, Art. 28 DPA, access/service boundaries). **Gate B / Paid Partner #2+**: Anthropic ZDR, Better Stack DPA (`#7529`), French-counsel MSA/ToS v3, MFA AAL2, reservation-aware credit/spend-limit ledger + kill switch, least-privilege customer GitHub App, pre-LLM redaction, off-hot-path WORM audit log, Takeover & Offboarding Runbook. |
| **T3** | **Cut Over to Figma V1 (Wave 4)** | Replace the 31-route CaaS UI with the Figma V1 6-destination founder architecture (`Home`, `CTO`, `Roadmap`, `To approve`, `Product`, `Settings`), WCAG 2.2 AA mobile-first PWA. |
| **T4** | **Validate 3–5 Design Partners → Expand** | Convert 10–17 external readiness assessments into 3–5 true Segment B design partners passing the end-to-end acceptance test, validate direct unit economics at 100% credit redemption, then unlock Segment A and Phase 2+ CaaS. |

### Architecture Decision: PWA-First

The platform ships as a Progressive Web App. One Next.js codebase covers web browsers, mobile (installable PWA), and desktop (installable PWA). Native apps (Electron, React Native) are deferred unless PWA hits real limits reported by users.

**Known iOS limitations (CTO review):** Push notifications require iOS 16.4+ and home-screen installation. No background execution — WebSocket drops when app is backgrounded. Service worker caches evicted after ~14 days of non-use. Email fallback needed for review gate notifications.

### Architecture Decision: 3-Tier Service Automation (Brainstorm 2026-03-23)

Founders validated service automation as a high-value feature. Server-side Playwright was rejected (HIGH risk from CTO, CLO, CFO). Brainstorm produced a 3-tier architecture:

| Tier | Platform | Coverage | How |
|------|----------|----------|-----|
| **API + MCP** | All (web, mobile, desktop) | ~80% of services | Direct API calls and MCP server integrations. User provides API tokens, stored with BYOK-grade encryption. Deterministic, versioned, no browser needed. |
| **Local Playwright** | Desktop native app only | ~15% (no API/MCP available) | Electron/Tauri desktop app runs Playwright on user's machine. Same pattern as CLI plugin. User's own browser, credentials, and session. |
| **Guided instructions** | Web + mobile (fallback) | ~5% remainder | Agent provides step-by-step with deep links and review gates. |

MCP is a first-class integration tier alongside REST APIs. Services that publish MCP servers (and this list is growing rapidly) get zero-config integration — the agent connects to the service's MCP server directly, no custom API wrapper needed.

The desktop native app earns its existence specifically because browser automation is impossible on PWA, iOS, or Android. This is not "wrapping the web app" — it provides a capability no other surface can.

Full brainstorm: `knowledge-base/project/brainstorms/archive/20261012-213508-2026-03-23-browser-automation-cloud-platform-brainstorm.md`

---

## Domain Review Summary (2026-03-23)

This roadmap was reviewed by CTO, CLO, CFO, and CMO before finalization.

| Domain | Key Finding | Impact on Roadmap |
|--------|------------|-------------------|
| **CTO** | Multi-turn conversation is broken (agent has amnesia between turns). Not "partial" — functionally absent. | Promoted multi-turn to P1. Reordered P3. |
| **CTO** | Pin Agent SDK to exact version (`0.2.80`, not `^0.2.80`). Add basic WS rate limiting to P2. | Added to P1 and P2 respectively. |
| **CLO** | Conversation history is a new PII category not in privacy docs. AUP and Cookie Policy not updated for Web Platform. | Added legal updates to P2. |
| **CLO** | Browser automation creates undisclosed agency liability. Needs dedicated legal framework before shipping. | Playwright deferred pending brainstorm + legal architecture. |
| **CFO** | ~$81/mo product COGS (break-even 2 users at $49/mo), ~$491/mo all-in (break-even ~11 users). BYOK eliminates per-user LLM cost. Dev-tooling (Claude Code Max seats, GitHub Copilot) classed R&D, not COGS — see [finance/cost-model.md](../finance/cost-model.md). Reconciled 2026-04-23 (#2835); prior EUR 35-44 figure was stale. | No structural change. Confirmed pricing gate sequencing is correct. |
| **CFO** | Finance cost model shipped 2026-04-23 in #2835. Pricing Gate #4 partially addressed (affordability only). | Buildability dimension remains with CPO/CTO. |
| **CMO** | Every public surface says "plugin." Roadmap says "cloud platform." Live contradiction. | Added marketing positioning gate before P4 recruitment. |
| **CMO** | At least 3/10 recruited founders must NOT be Claude Code users. | Added recruitment mix constraint to P4. |

---

## Current State (2026-12-12)

<!-- markdownlint-disable MD038 MD037 -->
<!-- #7927: MD038 on this table is cosmetic. Verified with the repo's own markdown-it:
     every span here renders with no edge space (CommonMark strips a single leading and
     trailing space), except one where the leading space is the point -- the cell
     documents a string that is APPENDED, so its space is content. A disable-line comment
     cannot be used: GFM discards anything past a row's closing pipe. -->
| Dimension | Status |
|-----------|--------|
| Financial posture | **BYOK per-user `$49/mo` model VOID for Segment B (`#13980`).** Baseline fixed platform floor: **$380.74/mo** active infrastructure COGS and **>= $1,320.59/mo** all-in fixed + R&D floor (`expenses.md@2026-12-09`, retired `$0.62` Inngest volume pruned 2026-12-12). Under Soleur-managed Segment B execution, per-partner direct COGS now includes variable LLM inference, sandbox compute, observability, unbillable retry overhead, and shadow-priced human engineering/review time — to be measured empirically across design partners 1–5 (`finance/cost-model.md`). |
| Phase 1 (Close the Loop) | Complete. Milestone closed. 0 open, 15 closed. |
| Phase 2 (Secure for Beta) | Complete. Milestone closed. 0 open, 20 closed. |
| Phase 3 (Make it Sticky) | Complete. Milestone closed. 0 open, 175 closed. QA Gate (#2108) closed 2026-05-26. Agent work visualization (#2004) moved to Phase 4. KB chat sidebar (#2345) shipped PR #2347. |
| Phase 4 (Validate + Scale) | In progress — realigned to **Segment B Design-Partner Validation (`#13980`, Waves 0–4)** under soft freeze on off-ICP work (with named Model 1 soft-freeze exception **4.4a / [#14404](https://github.com/jikig-ai/soleur/issues/14404)** for hosted OpenCode OpenRouter onboarding, CPO-owned / CTO-co-owned); counts are not frozen here — derive them from the milestone itself: `gh api repos/jikig-ai/soleur/milestones --paginate -q '.[] | select(.title=="Phase 4: Validate + Scale") | "open=\(.open_issues) closed=\(.closed_issues)"'`. Active program: Wave 0 content-queue hold, Price takedown, Wave 1 canonical KB + Notion/designer alignment, Wave 2a `/api/apply` intake route, Wave 2b `soleur.ai` rewrite, `FR2b` app partner-mode bridge (separate plan), Wave 3 Paid Partner #2+ trust/legal/billing gates, Wave 4 Figma V1 cutover. **Isolation (4.6–4.6b):** bwrap retained for partners 1–5; gVisor (`#9842`) deferred until 5+ concurrent tenants (`ADR-325`). **Governance:** Linear plans (`#14004`), GitHub executes; marquee-customer track parked. |
| Phase 5 (Desktop Native App) | Defined. 6 open, 0 closed. Trigger-gated on user demand. All 6 issues (5.1–5.6) in Phase 5 milestone. |
| Post-MVP / Later | counts are not frozen here — derive them from the milestone itself: `gh api repos/jikig-ai/soleur/milestones --paginate -q '.[] | select(.title=="Post-MVP / Later") | "open=\(.open_issues) closed=\(.closed_issues)"'`. (Includes parked Phase 2+ CaaS items, secondary site refresh `#14001`, and named `#13980` soft-freeze exception **L47 / [#14819](https://github.com/jikig-ai/soleur/issues/14819) / [#14821](https://github.com/jikig-ai/soleur/issues/14821)** for the dark-launch Mistral Vibe CLI harness adapter.) |
| Beta / Design-Partner cohort | **0 true Segment B design partners validated (2 non-ICP learning exceptions recorded).** Early testers **Skouer** (onboarded 2026-08-06, self-hosted CLI on Clever Cloud + PostgREST) and **Network Sealant** (recorded 2026-09-28, Segment A greenfield profile) remain active learning pilots explicitly tagged as **non-ICP exceptions** in Segment B metrics (`sales/segment-b-qualification-scorecard.md`). Target: 10–17 external assessments → 3–5 true Segment B design partners passing the acceptance test. |
| Pricing gates passed | 0 of 5 (Segment B — no public prices during beta) |
<!-- markdownlint-enable MD038 MD037 -->

---

## Phases

### Phase 1: Close the Loop (Mobile-First, PWA)

**Objective:** A new user signs up from any device, has a real multi-turn conversation with a domain leader, and sees agent output without errors. The app is installable as a PWA.

| # | Feature | Priority | Issue | Status |
|---|---------|----------|-------|--------|
| 1.1 | BYOK decryption fix | P1 | [#667](https://github.com/jikig-ai/soleur/issues/667) | Done |
| 1.2 | Integration tests (WebSocket, auth, session) | P1 | [#668](https://github.com/jikig-ai/soleur/issues/668) | Done |
| 1.3 | KB 404 placeholder (graceful empty state) | P2 | [#669](https://github.com/jikig-ai/soleur/issues/669) | Done |
| 1.4 | Vendor DPA review (Supabase, Stripe, Hetzner, Cloudflare) | P1 | [#670](https://github.com/jikig-ai/soleur/issues/670) | Done |
| 1.5 | Mobile-first responsive UI (sidebar → hamburger menu, touch-optimized nav) | P1 | [#1041](https://github.com/jikig-ai/soleur/issues/1041) | Done |
| 1.6 | PWA manifest + service worker + installability (app shell caching only, no offline mode) | P1 | [#1042](https://github.com/jikig-ai/soleur/issues/1042) | Done |
| 1.7 | Verify production deployment (end-to-end loop) | P1 | [#1075](https://github.com/jikig-ai/soleur/issues/1075) | Done |
| 1.8 | **Multi-turn conversation continuity** (architecture choice deferred to CTO during spec) | P1 | [#1044](https://github.com/jikig-ai/soleur/issues/1044) | Done |
| 1.9 | Pin Agent SDK to exact version (`0.2.80`) | P1 | [#1045](https://github.com/jikig-ai/soleur/issues/1045) | Done |
| 1.10 | **Project repo connection** — clone founder's GitHub repo (public or private via GitHub App), install latest Soleur plugin, keep plugin updated | P1 | [#1060](https://github.com/jikig-ai/soleur/issues/1060) | Done |
| 1.11 | **Tag-and-route conversation model** — one chat input, system routes to relevant leaders, no dedicated domain leader pages | P1 | [#1059](https://github.com/jikig-ai/soleur/issues/1059) | Done |

**Why 1.8 is P1 (CTO review):** "A chat product where the agent forgets everything after one turn is not viable even for beta. It will be the first thing every user notices." Each message currently spawns a fresh agent with no memory of prior exchange. `persistSession: false` is explicitly set. **Dependency note:** The multi-turn architecture choice (CTO decision during spec) has downstream implications for 2.4 (GDPR account deletion — what conversation data must be purged?), 2.9 (privacy docs — what is stored?), and 3.3 (conversation inbox — what is displayed?).

**Why 1.10 is P1:** Without the founder's actual project repo and the Soleur plugin installed, agents operate in a vacuum — no codebase context, no skills, no domain leaders, no institutional memory. The workspace must be the founder's real project, not an empty shell. Supports both public and private repos via GitHub App installation tokens — no deploy keys or long-lived credentials needed.

**Why 1.11 is P1:** The current domain leader selector page consumes significant UI real estate and will be torn down for tag-and-route in P3 — building throwaway pages is wasted effort. The tag-and-route model is simpler for P1: one chat input with system routing (same pattern as the brainstorm skill's domain assessment) instead of 8 dedicated domain leader pages. Build the right UX once rather than building and tearing down the wrong one.

**Deferred from P1:**

- ~~1.12 Telegram bridge~~ → Removed in April 2026 — will redesign as channel connector using unified backend.
- ~~Private repo support for 1.10~~ → Included in P1. GitHub App tokens provide identical security for both public and private repos.

**UX Vision: L2 → L4**

- **L2 (MVP):** KB viewer renders `roadmap.md` with progress indicators. Founder reads their own roadmap.
- **L4 (North Star):** Interactive command center — visual roadmap, department activity, drag-to-reprioritize, inline conversations on any artifact. The founder's operating system.

**Exit criteria:**

- New user completes signup, BYOK, multi-turn conversation on mobile browser
- Agent runs against the founder's actual project repo with Soleur plugin installed
- Agent remembers context across turns within a conversation
- Conversations route to relevant domain leaders automatically (no dedicated department pages)
- PWA installable on iOS, Android, desktop Chrome/Edge
- Lighthouse mobile score > 80

---

### Phase 2: Secure for Beta

**Objective:** Defensible security, legal, and UX posture. No external user touches the platform until every must-pass gate clears.

| # | Feature | Priority | Source | Status |
|---|---------|----------|--------|--------|
| 2.1 | Security audit (OWASP top 10, BYOK handling, workspace isolation, path traversal) | P1 | [#674](https://github.com/jikig-ai/soleur/issues/674) | Done |
| 2.2 | CSP + CORS headers on all routes | P1 | [#674](https://github.com/jikig-ai/soleur/issues/674) | Done |
| 2.3 | Session timeout + WebSocket expiry on idle | P1 | [#674](https://github.com/jikig-ai/soleur/issues/674) | Done |
| 2.4 | Account deletion + data purge (GDPR) | P1 | [#674](https://github.com/jikig-ai/soleur/issues/674), [#1376](https://github.com/jikig-ai/soleur/issues/1376) | Done |
| 2.5 | Basic WebSocket rate limiting (per-IP connection throttle) | P1 | [#1046](https://github.com/jikig-ai/soleur/issues/1046) | Done |
| 2.6 | Add `/proc` to sandbox deny list | P1 | [#1047](https://github.com/jikig-ai/soleur/issues/1047) | Done |
| 2.7 | Update AUP for Web Platform scope | P1 | [#1048](https://github.com/jikig-ai/soleur/issues/1048) | Done |
| 2.8 | Update Cookie Policy for app.soleur.ai | P1 | [#1048](https://github.com/jikig-ai/soleur/issues/1048) | Done |
| 2.9 | Add conversation history to Privacy Policy, DPD, GDPR register | P1 | [#1048](https://github.com/jikig-ai/soleur/issues/1048) | Done |
| 2.10 | Error + empty states (agent failure, network loss, rate limit) | P2 | [#674](https://github.com/jikig-ai/soleur/issues/674) | Done |
| 2.11 | First-time onboarding walkthrough (include PWA install guidance for iOS) | P2 | [#1375](https://github.com/jikig-ai/soleur/issues/1375) | Done |
| 2.12 | UX audit of all Phase 1 screens | P2 | [#674](https://github.com/jikig-ai/soleur/issues/674) | Done |
| 2.13 | Supply chain dependency hardening (lockfile integrity, pinning, scanning) | P1 | [#1174](https://github.com/jikig-ai/soleur/issues/1174) | Done |
| 2.14 | OAuth sign-in (Google, Apple, GitHub, Microsoft) via Supabase redirect flow | P2 | [#1210](https://github.com/jikig-ai/soleur/issues/1210) | Done |

**Exit criteria (beta launch gate):**

| Gate | Pass/Fail | Criteria |
|------|-----------|----------|
| Security audit complete | Must pass | 0 critical or high findings open |
| CSP + CORS deployed | Must pass | Headers present on all routes |
| Session timeout active | Must pass | Idle sessions expire, WebSocket connections close |
| Account deletion works | Must pass | User can delete account and all data (GDPR) |
| WS rate limiting active | Must pass | IP-based throttle prevents auth exhaustion |
| Legal docs updated | Must pass | AUP, Cookie Policy, and privacy docs cover Web Platform + conversation data |
| Error states visible | Must pass | Agent failure, network loss, empty states render meaningful messages |
| Onboarding walkthrough | Should pass | First-time user completes the loop without external docs |
| Integration tests green | Must pass | Auth, WebSocket, session tests pass in CI |
| Supply chain hardened | Must pass | Exact version pinning, lockfile integrity in CI, dependency review on all PRs |
| OAuth sign-in functional | Should pass | Google, Apple, GitHub, Microsoft OAuth buttons work on login/signup; legal docs updated |

---

### Phase 3: Make it Sticky

**Objective:** Turn "I tried it" into "I use it daily." Close the review loop and make the compounding moat visible.

**Sequencing (per CTO review):** KB API and viewer before inbox.

| # | Feature | Priority | Issue | Status |
|---|---------|----------|-------|--------|
| 3.1 | KB REST API (file tree, content, search) | P1 | [#1688](https://github.com/jikig-ai/soleur/issues/1688) | Done |
| 3.2 | KB viewer UI (sidebar tree, markdown rendering, search) | P1 | [#1689](https://github.com/jikig-ai/soleur/issues/1689) | Done |
| 3.3 | Conversation inbox with status badges | P1 | [#1690](https://github.com/jikig-ai/soleur/issues/1690) | Done |
| 3.4 | API + MCP service integrations (Cloudflare, Stripe, Plausible first) | P1 | [#1050](https://github.com/jikig-ai/soleur/issues/1050) | Done |
| 3.5 | Secure token storage for third-party APIs (BYOK-grade encryption) | P1 | [#1076](https://github.com/jikig-ai/soleur/issues/1076) | Done |
| 3.6 | Usage/cost indicator (BYOK spending) | P2 | [#1691](https://github.com/jikig-ai/soleur/issues/1691) | Done |
| 3.7 | Review gate notifications (PWA push + email fallback for iOS) | P2 | [#1049](https://github.com/jikig-ai/soleur/issues/1049) | Done |
| 3.8 | Guided instructions fallback (deep links + review gates for services without API/MCP) | P2 | [#1077](https://github.com/jikig-ai/soleur/issues/1077) | Done |
| 3.9 | Chat UX redesign — remove department grid, @-mention autocomplete, auto-routing, sidebar | P2 | [#1289](https://github.com/jikig-ai/soleur/issues/1289) | Done (completed in P2) |
| 3.10 | CI/CD integration (parent — decomposed into 3.10a-d) | P1 | [#1062](https://github.com/jikig-ai/soleur/issues/1062) | Done |
| 3.10a | GitHub App + server-side proxy infrastructure | P1 | [#1926](https://github.com/jikig-ai/soleur/issues/1926) | Done |
| 3.10b | Read CI status and logs via proxy | P1 | [#1927](https://github.com/jikig-ai/soleur/issues/1927) | Done |
| 3.10c | Trigger GitHub Actions workflows via proxy | P1 | [#1928](https://github.com/jikig-ai/soleur/issues/1928) | Done |
| 3.10d | Open PRs via proxy (push to feature branches) | P1 | [#1929](https://github.com/jikig-ai/soleur/issues/1929) | Done |
| 3.11 | Product analytics instrumentation for P4 validation metrics (domain engagement, session frequency, KB growth) | P1 | [#1063](https://github.com/jikig-ai/soleur/issues/1063) | Done |
| 3.12 | Pricing page (soleur.ai) | P1 | [#656](https://github.com/jikig-ai/soleur/issues/656) | Done |
| 3.13 | Subscription management (cancel, upgrade/downgrade) | P1 | [#1078](https://github.com/jikig-ai/soleur/issues/1078) | Done |
| 3.14 | Invoice history + failed payment handling | P2 | [#1079](https://github.com/jikig-ai/soleur/issues/1079) | Done |
| 3.15 | Fix meta tags not rendering in production HTML (OG, canonical, Twitter cards) | P0 | [#1121](https://github.com/jikig-ai/soleur/issues/1121) | Done |
| 3.16 | Start Fresh onboarding — guided first-run with foundation cards (vision, brand, validation, legal) | P1 | [#1751](https://github.com/jikig-ai/soleur/issues/1751) | Done |
| 3.17 | Post-connect sync proposal and project status report | P1 | [#1772](https://github.com/jikig-ai/soleur/issues/1772) | Done |
| 3.18 | KB items, KB, and session sharing (read-only external access with signup CTAs, revocable) | P2 | [#1745](https://github.com/jikig-ai/soleur/issues/1745) | Done |
| 3.19 | Chat attachments (images + PDFs via Supabase Storage, presigned URL upload, AI processing via filesystem write) | P2 | [#1961](https://github.com/jikig-ai/soleur/issues/1961) | Done |
| 3.20 | KB file upload (images, PDFs, CSV, TXT, DOCX via GitHub Contents API, per-directory upload button, binary file preview) | P3 | [#1974](https://github.com/jikig-ai/soleur/issues/1974) | Done |
| 3.21 | Agent work visualization in UX (show agent activity, progress, and outputs) | P2 | [#2004](https://github.com/jikig-ai/soleur/issues/2004) | Moved to Phase 4 |
| 3.22 | Service automation feature announcement (marketing content for launch) | P3 | [#1944](https://github.com/jikig-ai/soleur/issues/1944) | Done |
| 3.23 | `soleur:ux-audit` — recurring UX-review agent loop (calibration gate for P4 self-service UX) | P2 | [#2341](https://github.com/jikig-ai/soleur/issues/2341) | Done |
| 3.24 | Collapsible sidebars (main nav, KB, Team Settings) — first proof-of-loop artifact for 3.23 | P2 | [#2342](https://github.com/jikig-ai/soleur/issues/2342) | Done |
| 3.25 | Exclude agent-authored issues from auto-fix and auto-triage (governance for 3.23) | P2 | [#2344](https://github.com/jikig-ai/soleur/issues/2344) | Done |
| 3.26 | KB chat sidebar (in-doc chat panel + selection-as-context, replaces "Chat about this" new-window) | P3 | [#2345](https://github.com/jikig-ai/soleur/issues/2345) | Shipped in PR #2347 (2026-04-15), flag-gated off in prd until one-week soak |
| 3.27 | Fix invalid `ollama launch claude` command on /getting-started/ (trust-breaking on install page) | P0 | [#2550](https://github.com/jikig-ai/soleur/issues/2550) | Done |
| 3.28 | Cloudflare 403 blocks GPTBot/ClaudeBot/PerplexityBot on soleur.ai (WAF allowlist via terraform — blocks all AEO investment downstream) | P0 | [#2662](https://github.com/jikig-ai/soleur/issues/2662) | Done |
| 3.29 | Command Center server-side agentic runtime (alignment + hardening) | P1 | [#3244](https://github.com/jikig-ai/soleur/issues/3244) | Done |
| 3.30 | Chat + KB attachments: `.md`/`.txt` uploads across conversations, Concierge and KB (extends 3.19/3.20); restore composer attach/send icons collapsed by the Button primitive | P1 | [#9296](https://github.com/jikig-ai/soleur/issues/9296) | Done (PR #9290, merged 2026-09-30) |

**Why 3.1-3.2 matter:** The knowledge base is the compounding moat. If founders cannot see plans, brainstorms, brand guides, and competitive analyses their agents produced, the value is invisible. The KB viewer closes the review loop.

**Why 3.3 matters:** A solo founder triggers agents, steps away, returns later. The inbox is the landing page that shows what happened and what needs attention.

**Why 3.4-3.5 matter:** Founders validated service automation as a high-value feature. The 3-tier architecture (API + MCP everywhere, local Playwright on desktop, guided fallback) delivers both guidance and automation. API + MCP integrations cover ~80% of services with zero browser overhead. MCP is a first-class integration tier — services publishing MCP servers get zero-config integration.

**Exit criteria:**

- User can browse KB artifacts produced by agents
- User can see conversation history with status badges (active, waiting, completed, failed)
- Agent can provision Cloudflare zones, Stripe accounts, and Plausible sites via API/MCP
- Review gate notifications reach the user even when offline (push or email)
- Pricing page live, subscription management works (cancel, upgrade), failed payment handling in place
- Product analytics tracking domain engagement, session frequency, and KB growth per user

---

### Pre-Phase 4: Marketing Positioning Gate (CMO review)

Before recruiting founders, all public surfaces must reflect the cloud platform positioning. ~5 hours of work.

| # | Item | Effort | Status |
|---|------|--------|--------|
| M1 | Update brand guide positioning (remove plugin framing, cloud platform as primary) | 30 min | Done — [#1004](https://github.com/jikig-ai/soleur/issues/1004) |
| M2 | Update homepage hero subtitle + meta description (remove "plugin" from meta descriptions) | 30 min | Done — [#1129](https://github.com/jikig-ai/soleur/issues/1129) |
| M3 | Update marketing strategy for cloud pivot | 2 hours | Done — [#1051](https://github.com/jikig-ai/soleur/issues/1051) |
| M4 | Draft recruitment messaging templates per channel | 2 hours | Done — [#1445](https://github.com/jikig-ai/soleur/issues/1445) (`knowledge-base/marketing/recruitment-messaging-templates.md`) |
| M5 | Update Getting Started page (cloud platform primary, CLI plugin secondary) | 2 hours | Done — [#1446](https://github.com/jikig-ai/soleur/issues/1446) |
| M6 | Standardize agent/skill counts across all surfaces | 2 hours | Done — [#1447](https://github.com/jikig-ai/soleur/issues/1447) |
| M7 | Exclude feed.xml from sitemap.xml | 15 min | Done — [#1122](https://github.com/jikig-ai/soleur/issues/1122) |
| M8 | Add case studies to Atom feed entries | 30 min | Done — [#1123](https://github.com/jikig-ai/soleur/issues/1123) |
| M9 | Fix author URL to point to About page (blocked by About page creation) | 30 min | Done — [#1124](https://github.com/jikig-ai/soleur/issues/1124) |
| M10 | Add external source citations to homepage (AEO/GEO citability — zero citations currently) | 1 hour | Done — [#1130](https://github.com/jikig-ai/soleur/issues/1130) |
| M11 | Surface "open source" differentiator on homepage and key pages (absent from headings/meta) | 1 hour | Done — [#1134](https://github.com/jikig-ai/soleur/issues/1134) |
| M12 | Homepage title tag contains zero target keywords (change to include "Company-as-a-Service") | 30 min | Done — [#2064](https://github.com/jikig-ai/soleur/issues/2064) |
| M13 | Homepage H1 targets no search query (add keyword-bearing heading) | 30 min | Done — [#2066](https://github.com/jikig-ai/soleur/issues/2066) |
| M14 | No canonical product definition for AI extraction (add extractable answer paragraph) | 1 hour | Done — [#2067](https://github.com/jikig-ai/soleur/issues/2067) |
| M15 | No author bylines on blog posts (add name, role, About link via template) | 30 min | Done — [#2068](https://github.com/jikig-ai/soleur/issues/2068) |
| M16 | About page lacks founder credentials and bio (add background, timeline, metrics) | 1 hour | Done — [#2069](https://github.com/jikig-ai/soleur/issues/2069) |
| M17 | Core pages have 0.7 citations/page vs blog 3.1 (add 2+ external citations per core page) | 2 hours | Done — [#2070](https://github.com/jikig-ai/soleur/issues/2070) |
| M18 | Homepage H1/tagline out of sync with brand guide 2026-03-26 (swap CaaS framing for "Stop hiring. Start delegating.") | 30 min | Done — [#2551](https://github.com/jikig-ai/soleur/issues/2551) |
| M19 | Homepage SEO title targets zero-volume "company-as-a-service platform" keyword (apply audit R1/R2) | 30 min | Done — [#2552](https://github.com/jikig-ai/soleur/issues/2552) |
| M20 | /about/ missing FAQ + FAQPage schema (add 4-5 Q&As with JSON-LD for AI extraction) | 1 hour | Done — [#2553](https://github.com/jikig-ai/soleur/issues/2553) |
| M21 | Zero third-party validation sitewide caps AEO at B- (GitHub stars, directory submissions, external case study, "as seen in" strip) | 4 hours | Done — [#2554](https://github.com/jikig-ai/soleur/issues/2554) |
| M22 | Core pages carry <1 external citation each (add 2+ external citations to /agents/, /skills/, /getting-started/) | 2 hours | Done — [#2555](https://github.com/jikig-ai/soleur/issues/2555) |
| M23 | Ship Claude Code plugin pillar article (3,500-4,500 words — highest-intent acquisition channel matching install path) | 8 hours | Done — [#2559](https://github.com/jikig-ai/soleur/issues/2559) |
| M24 | Ship AI CTO / AI CMO / Solo Founder AI Stack commercial cluster (P1.3, P1.4, P1.6 — closes pricing-page funnel) | 12 hours | Done — [#2560](https://github.com/jikig-ai/soleur/issues/2560) |
| M25 | Agentic engineering pillar + /glossary/ (P1.2 + P3.4 — closes core-vs-blog AEO gap, addresses AEO P1-1/P2-1) | 6 hours | Done — [#2561](https://github.com/jikig-ai/soleur/issues/2561) |
| M26 | Reconcile agent/skill/department count drift across site + brand guide (E-E-A-T trust; homepage 65/66, pricing 65, brand guide 63/62, stat blocks 60+) | 1 hour | Done — [#2659](https://github.com/jikig-ai/soleur/issues/2659) |
| M27 | Add "Company-as-a-Service" to homepage H1/H2 anchor (positioning keyword missing from primary headings) | 30 min | Done — [#2657](https://github.com/jikig-ai/soleur/issues/2657) |
| M28 | Promote CaaS pillar from /blog/ to top-level /company-as-a-service/ (positioning URL real estate) | 2 hours | Done — [#2658](https://github.com/jikig-ai/soleur/issues/2658) |
| M29 | Rewrite /vision/ H2s with search-intent language (low-volume heading copy) | 1 hour | Done — [#2663](https://github.com/jikig-ai/soleur/issues/2663) |
| M30 | Rewrite homepage FAQ "Is Soleur free?" — remove Spark-tier reference (stale pricing framing) | 30 min | Done — [#2664](https://github.com/jikig-ai/soleur/issues/2664) |
| M31 | Cite $95K/mo replacement-cost table on /pricing/ (add linked source footnote for trust/citability) | 30 min | Done — [#2665](https://github.com/jikig-ai/soleur/issues/2665) |
| M32 | Add Organization JSON-LD to homepage (AI-extractable entity markup) | 30 min | Done — [#2666](https://github.com/jikig-ai/soleur/issues/2666) |
| M33 | Add FAQ + FAQPage JSON-LD to /pricing/ (AEO #1 gap on #2 search-intent page) | 1 hour | Done — [#2707](https://github.com/jikig-ai/soleur/issues/2707) |
| M34 | Resolve homepage `<title>` conflict (Eleventy vs Next.js split signals) | 1 hour | Done — [#2708](https://github.com/jikig-ai/soleur/issues/2708) |
| M35 | Fix bare single-word `<title>` on /pricing/, /community/, /blog/ (add brand anchor for SERP CTR) | 30 min | Done — [#2709](https://github.com/jikig-ai/soleur/issues/2709) |
| M36 | Add inline author card to blog posts (E-E-A-T — photo, bio, credentials, Person JSON-LD) | 2 hours | Done — [#2711](https://github.com/jikig-ai/soleur/issues/2711) |
| M37 | Ship Billion-Dollar Solo Founder Stack pillar (P1.7 — category-owner slot, matches brand positioning) | 8 hours | Done — [#2712](https://github.com/jikig-ai/soleur/issues/2712) |
| M38 | Rewrite /agents/ title + H1 with keyword-dense modifiers (acquisition page carries weak SERP/H1 signals) | 30 min | Done — [#2806](https://github.com/jikig-ai/soleur/issues/2806) |
| M39 | Remove "world's first" superlative from /vision/ (unprovable claim erodes AEO/E-E-A-T trust) | 15 min | Done — [#2804](https://github.com/jikig-ai/soleur/issues/2804) |
| M40 | Remove "6 GitHub Stars" vanity stat from homepage hero (low number undermines credibility) | 15 min | Done — [#2805](https://github.com/jikig-ai/soleur/issues/2805) |
| M41 | Replace hard "66 AI agents" with "60+" soft floor across homepage/pricing/about (count drift trust risk) | 30 min | Done — [#3165](https://github.com/jikig-ai/soleur/issues/3165) |
| M42 | Define "Concurrent Conversations" inline on /pricing/ (jargon term blocks pricing comprehension) | 30 min | Done — [#3166](https://github.com/jikig-ai/soleur/issues/3166) |
| M43 | Replace bare /about/ H1 with full entity H1 (entity SEO + E-E-A-T) | 30 min | Done — [#3167](https://github.com/jikig-ai/soleur/issues/3167) |
| M44 | Add memory-first deck-line under homepage H1 (positioning differentiator absent above the fold) | 30 min | Done — [#3168](https://github.com/jikig-ai/soleur/issues/3168) |
| M45 | Add stat-led summary paragraph below hero on every evergreen page (AEO extractability) | 2 hours | Done — [#3169](https://github.com/jikig-ai/soleur/issues/3169) |
| M46 | Add "last updated" + author byline to every evergreen page (E-E-A-T freshness signal) | 2 hours | Done — [#3170](https://github.com/jikig-ai/soleur/issues/3170) |
| M47 | Confirm/add FAQPage JSON-LD on every Q&A block (AEO rich-result coverage) | 2 hours | Done — [#3171](https://github.com/jikig-ai/soleur/issues/3171) |
| M48 | Pick canonical host (apex vs www) and align all signals (split signals dilute SEO) | 1 hour | Done — [#3172](https://github.com/jikig-ai/soleur/issues/3172) |
| M49 | Fix BlogPosting.image to use post-specific OG image (Discover rich-image thumbnails) | 1 hour | Done — [#3173](https://github.com/jikig-ai/soleur/issues/3173) |
| M50 | Reshape Person.knowsAbout topical fields (entity topical-authority signal) | 1 hour | Done — [#3174](https://github.com/jikig-ai/soleur/issues/3174) |
| M51 | Pillar /company-as-a-service/ — own the category (positioning URL real estate) | 8 hours | Done — [#3175](https://github.com/jikig-ai/soleur/issues/3175) |
| M52 | Pillar /ai-agents-for-solo-founders/ — head-term capture (highest-volume acquisition keyword) | 8 hours | Done — [#3176](https://github.com/jikig-ai/soleur/issues/3176) |
| M53 | Cluster /blog/claude-code-plugin-vs-skill-vs-mcp/ (matches install-path acquisition channel) | 4 hours | Done — [#3177](https://github.com/jikig-ai/soleur/issues/3177) |
| M54 | Rewrite /vision/ to remove internal codenames ("vessel", "Global Brain", "Decision Ledger") — brand-voice + AEO citation hygiene | 2 hours | Done — [#3993](https://github.com/jikig-ai/soleur/issues/3993) |
| M55 | Add `last_updated` metadata + stat-led summary paragraphs across evergreen pages (clears AEO Presence ≥55% gate from #2615) | 2 hours | Done — [#3994](https://github.com/jikig-ai/soleur/issues/3994) |
| M56 | Inline-define "concurrent conversations" on /pricing/ (Authority + Entity-Clarity dimensions; tracks alongside M42) | 30 min | Done — [#3995](https://github.com/jikig-ai/soleur/issues/3995) |
| M57 | Promote Cursor/Copilot comparison out of collapsed `<details>` on homepage (commercial-investigation AEO extractability) | 1 hour | Done — [#3996](https://github.com/jikig-ai/soleur/issues/3996) |
| M58 | Rewrite /getting-started/ title to surface non-brand keywords (acquisition page SERP CTR) | 30 min | Done — [#4405](https://github.com/jikig-ai/soleur/issues/4405) |
| M59 | Rewrite /blog/ index title + meta to surface category keywords (blog hub discoverability) | 30 min | Done — [#4406](https://github.com/jikig-ai/soleur/issues/4406) |
| M60 | Add meta descriptions across all sampled pages (sitewide SERP CTR + AEO) | 2 hours | Done — [#4407](https://github.com/jikig-ai/soleur/issues/4407) |
| M61 | Ship standalone /compare/soleur-vs-cursor/ comparison page (commercial-investigation cluster) | 4 hours | Done — [#4408](https://github.com/jikig-ai/soleur/issues/4408) |
| M62 | Ship /compare/soleur-vs-devin/ comparison page (commercial-investigation cluster) | 4 hours | Done — [#4409](https://github.com/jikig-ai/soleur/issues/4409) |
| M63 | Add summary paragraph + 2-3 external citations to /getting-started/ (AEO extractability + E-E-A-T) | 1 hour | Done — [#4410](https://github.com/jikig-ai/soleur/issues/4410) |

**Gate:** No recruitment outreach until M1-M4, M12-M17, and M18-M63 complete. **All 63 items closed as of 2026-06-08 — Marketing Gate cleared.**

---

### Pre-Phase 4: Multi-User Readiness Gate (CPO review)

Before recruiting founders, the platform must handle multiple users signing up and getting their own workspaces.

| # | Item | Status |
|---|------|--------|
| MU1 | Signup provisions a workspace (git clone + plugin install per user) | [#1448](https://github.com/jikig-ai/soleur/issues/1448) Done |
| MU2 | BYOK encryption works per-tenant (each user's API key isolated) | [#1449](https://github.com/jikig-ai/soleur/issues/1449) Done |
| MU3 | Workspace isolation at process level (container isolation is P4 hardening, but basic isolation must work) | [#1450](https://github.com/jikig-ai/soleur/issues/1450) Done |
| MU4 | Team workspaces — multi-user invite/remove + workspace co-membership + JWT-claim org switching + Art 15/17/20 DSAR over workspace tables + WORM attestations + workspace-scoped sandbox + BYOK split | [#4229](https://github.com/jikig-ai/soleur/issues/4229) Done (PR [#4225](https://github.com/jikig-ai/soleur/pull/4225), closed 2026-05-21) — `FLAG_TEAM_WORKSPACE_INVITE=1` flip still gated on parallel legal-PR (`feat-team-workspace-legal-scaffolding`). Rollback: `knowledge-base/project/specs/archive/20261013-014038-feat-team-workspace-multi-user/rollback.md`. |
| MU4.1 | BYOK delegations — owner-funded co-member runs + UI surfaces + legal docs + consent gate | [#4232](https://github.com/jikig-ai/soleur/issues/4232) PR-A merged ([#4290](https://github.com/jikig-ai/soleur/pull/4290)); PR-B ([#4508](https://github.com/jikig-ai/soleur/pull/4508)) merged. Gated by `FLAG_BYOK_DELEGATIONS` (default OFF). Flag flip after Side Letter signed. |

**Gate:** All three must pass before any recruitment outreach.

---

### Phase 4: Validate + Scale

**Objective (Realigned 2026-12-12, `#13980`):** Validate the **Segment B AI Engineering Department** beachhead by taking 3–5 true Segment B design partners (non-technical founders/small teams `≤5` with an existing SaaS MVP, non-regulated) through the end-to-end takeover acceptance test, clearing Legal Gate A before production work and Wave 3 trust/legal/billing P0 gates before Paid Partner #2+, and validating direct unit economics before public pricing.

| # | Feature | Priority | Trigger | Status |
|---|---------|----------|---------|--------|
| 4.0 | **Segment B ICP & MVP Realignment (Waves 0–4)** — Wave 0 queue hold, Price takedown, Wave 1 canonical KB + Notion/designer alignment pack, Wave 2a `/api/apply` intake, Wave 2b `soleur.ai` rewrite, `FR2b` app partner-mode bridge (separate plan), Wave 3 Paid Partner #2+ trust/legal/billing P0s, Wave 4 Figma V1 cutover | **P0** | Active now | [#13980](https://github.com/jikig-ai/soleur/issues/13980) **In progress** (Waves 0–2 underway; Linear epics tracked in [#14004](https://github.com/jikig-ai/soleur/issues/14004); secondary site pass [#14001](https://github.com/jikig-ai/soleur/issues/14001)) |
| 4.1 | Source 10–17 external Segment B readiness assessments → 3–5 true Segment B design partners (excluding non-ICP learning exceptions Skouer & Network Sealant) | P1 | Wave 2b `soleur.ai` live + Legal Gate A ready | [#1439](https://github.com/jikig-ai/soleur/issues/1439) **Realigned — 0 true Segment B partners yet** (2 non-ICP learning exceptions recorded: Skouer CLI, Network Sealant Segment A) |
| 4.1a | Listicle outreach campaign (zero presence on high-traffic AI tool lists) | P1 | Marketing Gate complete | [#2073](https://github.com/jikig-ai/soleur/issues/2073) Done |
| 4.2 | Qualification & read-only readiness discovery calls *(realigned from legacy CaaS problem interviews)* | P1 | Wave 2b `soleur.ai` live + first qualified applications | [#1440](https://github.com/jikig-ai/soleur/issues/1440) Not started |
| 4.3 | Guided onboarding + Legal Gate A with 3–5 Segment B design partners | P1 | Go/no-go + Legal Gate A executed | [#1441](https://github.com/jikig-ai/soleur/issues/1441) Not started |
| 4.4 | End-to-end approved delivery & continuity tracking *(human-reviewed beta loop; supersedes legacy unassisted 2-week CaaS script)* | P1 | Partner onboarding complete | [#1442](https://github.com/jikig-ai/soleur/issues/1442) Not started |
| 4.4a | Hosted OpenCode OpenRouter onboarding *(named Model 1 soft-freeze exception, CPO owner / CTO co-owner)* — phased flag-off synthetic qualification (`PR B`), shared contracts (`PR C`), and 30-day non-EU Segment B customer-BYOK design-partner exception (`PR D`, up to 3 partners feeding `4.4`/`4.5` demand & unit-economics evidence; Soleur-managed Model 1 separately gated on Day-30 evidence & 5-party approval) | P1 | Named soft-freeze exception (`#13980`); PR D blocked on CLO `D6` (`L1`–`L3`), [#14514](https://github.com/jikig-ai/soleur/issues/14514), and live-browser WCAG 2.2 AA QA | [#14404](https://github.com/jikig-ai/soleur/issues/14404) In progress (Phase 0 & Gate 4 complete; Stage-1 `PR B` next) |
| 4.5 | Direct unit-economics & willingness-to-pay validation (3-part commercial model) | P1 | 3+ design partners pass acceptance test | [#1443](https://github.com/jikig-ai/soleur/issues/1443) Not started |
| 4.6 | Container-per-workspace isolation, delivered as the tenant sandboxed executor (a gVisor sandbox per session, a supervisor on the host, portable across hosting providers) | P1 | 5+ concurrent users | In progress (design: brainstorm + spec drafted, spike issues open). Epic [#9842](https://github.com/jikig-ai/soleur/issues/9842) open (brainstorm + spec on draft PR [#9832](https://github.com/jikig-ai/soleur/pull/9832), not merged); [#673](https://github.com/jikig-ai/soleur/issues/673) open. ADR-325 decides credential injection apart from the isolation runtime. It keeps bwrap for now, leaves gVisor per session (#9842) as the self-run option its spikes must still prove, and keeps a managed sandbox as the fallback if one of its switch conditions is met. |
| 4.6a | Agent-runtime sandbox research: keep bwrap + egress gateway, or move agent sessions to a managed sandbox (Cloudflare, Vercel, Kata) | P2 | Before 4.6 commits to a runtime | [#12517](https://github.com/jikig-ai/soleur/issues/12517) Done 2026-11-11: GO for keeping bwrap, with credentials injected at the outbound proxy (ADR-325, `adopting`). The spike (PR [#12518](https://github.com/jikig-ai/soleur/pull/12518), merged) ran off the production host; production rollout is [#11637](https://github.com/jikig-ai/soleur/issues/11637) (open). |
| 4.6b | Session telemetry from our own runtime records: session-hours per day and week, peak concurrent sessions, session length (median, p90, p99), share of sessions that call external services. Measures 4.6's "5+ concurrent users" trigger and the managed-sandbox break-even. If that trigger is hit before the gVisor executor (#9842) is ready, a managed sandbox can become the primary path under ADR-325, once its vendor trial and legal gates are met | P3 | Before deciding 4.6's trigger is hit | [#12601](https://github.com/jikig-ai/soleur/issues/12601) Not started. P3 while 2 testers keep the trigger far off; raise it when hosted onboarding resumes |
| 4.7 | Plan-based agent concurrency enforcement (slot limits per subscription tier) | P1 | Before public launch | [#1162](https://github.com/jikig-ai/soleur/issues/1162) Done; [#673](https://github.com/jikig-ai/soleur/issues/673) open (container work) |
| 4.8 | Resource monitoring (host CPU/RAM + concurrent session count; per-workspace cgroup accounting deferred to 4.6 container work) | P2 | Before beta invites | [#1052](https://github.com/jikig-ai/soleur/issues/1052) Done; [#673](https://github.com/jikig-ai/soleur/issues/673) open (cgroup accounting) |
| 4.9 | Monitoring + error tracking | P2 | 10+ users | [#673](https://github.com/jikig-ai/soleur/issues/673) |
| 4.10 | Stripe live mode activation | P1 | 4 of 5 pricing gates pass | [#1444](https://github.com/jikig-ai/soleur/issues/1444) Done |
| 4.11 | Skill security scan (LOW-RISK\|REVIEW\|HIGH-RISK advisory gate for skill-creator + agent-finder; brand-survival precondition for external skill-install UX) | P1 | Before guided onboarding (4.3) exposes third-party skill-install surface | [#2719](https://github.com/jikig-ai/soleur/issues/2719) Brainstormed |
| 4.12 | Alpha-tester terms + controller/processor posture (Art. 28(3) instrument for operator-assisted runs; LIA + Art. 30 records for repo observation) | P1 | Before tester #2 is onboarded — the determination is a **precondition** of the next onboarding, not a reaction to it | [#7331](https://github.com/jikig-ai/soleur/issues/7331) Determined 2026-08-06. The re-run for tester #2's hosted path (2026-09-27) is a draft awaiting counsel review; it is conditional on an executed Art. 28(3) instrument before GitHub connect |
| 4.13 | Evaluate the homepage hero CTA rollout (self-hosted install as the primary button, hosted waitlist kept visible; metrics and decision rule in the issue) | P2 | 14 to 28 days after the #9579 hero change ships (review date 2026-11-03) | [#9588](https://github.com/jikig-ai/soleur/issues/9588) Overdue: the 2026-11-03 review date passed with no decision recorded on the issue |
| 4.14 | launch-check skill: production-readiness and Soleur-baseline gap analysis for customer repos, read-only analysis with an opt-in, confirm-gated issue step (PR-A: skill + report; PR-B: severity-ranked epic with sub-issues) | P2 | After 4.12 (the run against a customer repo needs the executed Art. 28(3) instrument) | [#11910](https://github.com/jikig-ai/soleur/issues/11910) In progress. PR-A [#11867](https://github.com/jikig-ai/soleur/pull/11867) merged 2026-11-03, PR-B [#11949](https://github.com/jikig-ai/soleur/pull/11949) merged 2026-11-04. First customer run (Mode 2, decided 2026-11-05) waits on the executed Art. 28(3) annex, draft PR [#12182](https://github.com/jikig-ai/soleur/pull/12182): an AI-prepared draft with open counsel items, which the owner chose to proceed with without qualified counsel review. |
| 4.15 | Unsaved work survives a web deploy and a server change: count, then keep unsaved workspace copies across a deploy, then save them to the store | P2 | Switching on needs the owner's go | [#12870](https://github.com/jikig-ai/soleur/issues/12870) In progress; [#14806](https://github.com/jikig-ai/soleur/issues/14806) In progress. Read-only count merged 2026-12-29 ([#14870](https://github.com/jikig-ai/soleur/pull/14870)), not yet run. |

**Sourcing channels (Segment B):** Angel investors, VCs to portfolio companies, startup incubators, warm founder network, LinkedIn, and `soleur.ai/pricing/#apply` (after Wave 2b ships).

**Validation protocol (Segment B):**

1. **Eligibility & read-only assessment:** Screen via `segment-b-qualification-scorecard.md` (existing SaaS, non-regulated, founder-owned GitHub, TypeScript/JS or Python monolith); deliver read-only Production Readiness Checklist.
2. **Manual go/no-go + Legal Gate A:** Soleur founders approve takeover feasibility; execute design-partner agreement, Art. 28 DPA (`tenant-dpa-register.md`), and access/service-boundaries schedule before touching production.
3. **Approved delivery loop:** Run readiness fixes and feature requests through founder-approved plans (cost/time/risk), automated tests/security review, deploy via tenant GitHub Actions + Environments, and Mon–Fri CET business-hours escalation.
4. **Continuity & unit-economics check:** Verify persistent AI CTO memory across tasks and measure the 5 CFO direct-COGS metrics at 100% credit redemption.

**Exit criteria (Phase 4 — Segment B):**

- 3–5 true Segment B design partners (excluding Skouer and Network Sealant) pass the end-to-end takeover acceptance test
- 0 unapproved consequential actions (hard requirement)
- Wave 3 Paid Partner #2+ gates cleared (Anthropic ZDR, Better Stack DPA, French-counsel MSA/ToS v3 + Customer DPA, MFA AAL2, internal reservation-aware credit/spend-limit ledger + kill switch, least-privilege customer GitHub App, Takeover & Offboarding Runbook)
- 3+ partners validate ongoing willingness to pay under the 3-part commercial model with measured direct COGS
- Container isolation (`#9842` / `ADR-325`) triggered when concurrent tenants reach 5+

---

### Phase 5: Desktop Native App (Browser Automation)

**Objective:** Ship a desktop app (Electron or Tauri) that provides local Playwright browser automation — the one capability PWA cannot deliver. Triggered by user demand, not calendar.

| # | Feature | Priority | Issue | Trigger | Status |
|---|---------|----------|-------|---------|--------|
| 5.1 | Electron/Tauri app wrapping the web platform | P1 | [#1423](https://github.com/jikig-ai/soleur/issues/1423) | Beta users request browser automation | Not started |
| 5.2 | Local Playwright integration for third-party service setup | P1 | [#1425](https://github.com/jikig-ai/soleur/issues/1425) | Desktop app shipped | Not started |
| 5.3 | Reuse ops-provisioner guided setup pattern (3-phase: Setup, Configure, Verify) | P1 | [#1427](https://github.com/jikig-ai/soleur/issues/1427) | Playwright integrated | Not started |
| 5.4 | Auto-update mechanism | P2 | [#1428](https://github.com/jikig-ai/soleur/issues/1428) | Desktop app shipped | Not started |
| 5.5 | Code signing (macOS + Windows) | P1 | [#1429](https://github.com/jikig-ai/soleur/issues/1429) | Before distribution | Not started |
| 5.6 | A/B test Solo tier cap (2 vs 3 vs metered concurrent agents) | P2 | [#2625](https://github.com/jikig-ai/soleur/issues/2625) | Desktop app shipped | Not started |

**Why this phase exists:** Browser automation is impossible on PWA, iOS, and Android due to platform sandboxing. Only a native desktop app can run Playwright locally on the user's machine. This is the desktop app's reason to exist — not wrapping the web app, but providing a capability no other surface can.

**Electron vs. Tauri:** Decision deferred to planning. Electron is heavier (~200MB) but mature ecosystem. Tauri is lighter (~10MB) but uses system webview.

**Exit criteria:**

- Desktop app installable on macOS + Windows
- Agent can automate Cloudflare/Stripe/Plausible signup via local Playwright
- Pause at CAPTCHA/OAuth, user handles in their own browser
- Auto-updates work

---

### Post-MVP / Later

Low-priority improvements deferred until after validation. Revisit when the platform has active users.

| # | Item | Priority | Issue | Status |
|---|------|----------|-------|--------|
| L1 | Vision page H1 rewrite (zero keyword value — "Vision" alone) | P1 | [#1131](https://github.com/jikig-ai/soleur/issues/1131) | Done |
| L2 | Add external citations to AI Agents for Solo Founders guide | P1 | [#1132](https://github.com/jikig-ai/soleur/issues/1132) | Done |
| L3 | Add source citations to case study cost comparisons (5 posts) | P1 | [#1133](https://github.com/jikig-ai/soleur/issues/1133) | Done |
| L4 | Blog index has no topic categorization (add tags, categories, topic clusters) | P0 | [#2071](https://github.com/jikig-ai/soleur/issues/2071) | Done |
| L5 | Heading hierarchy issues on homepage and getting-started (h3 should be h2) | P1 | [#2072](https://github.com/jikig-ai/soleur/issues/2072) | Done |
| L6 | html lang="en" vs en-US inconsistency (align to en-US) | P1 | [#2074](https://github.com/jikig-ai/soleur/issues/2074) | Done |
| L7 | All blog posts share same generic OG image (create unique per-post images) | P2 | [#2075](https://github.com/jikig-ai/soleur/issues/2075) | Done |
| L8 | BlogPosting JSON-LD `image` uses site-wide OG, not per-post (blocks Google Discover rich-image thumbnails) | P2 | [#2556](https://github.com/jikig-ai/soleur/issues/2556) | Not started |
| L9 | `og:image:alt` hardcoded on all blog posts (reduces accessibility + social-share quality) | P2 | [#2557](https://github.com/jikig-ai/soleur/issues/2557) | Not started |
| L10 | Add explicit AI-crawler allow rules to robots.txt (GPTBot, ClaudeBot, PerplexityBot, Google-Extended — defensive) | P3 | [#2558](https://github.com/jikig-ai/soleur/issues/2558) | Not started |
| L11 | Rewrite /agents/ meta description with concrete number + outcome | P2 | [#2667](https://github.com/jikig-ai/soleur/issues/2667) | Not started |
| L12 | Add shared hub + sibling back-links for /blog/soleur-vs-*/ comparison cluster | P2 | [#2668](https://github.com/jikig-ai/soleur/issues/2668) | Not started |
| L13 | Split /getting-started/ intent — "Two ways to start" pattern. Raised to P1 by growth audit 2026-10-19 ([#10516](https://github.com/jikig-ai/soleur/issues/10516)): the homepage self-host CTA now lands visitors here. Worse per growth audit 2026-10-26 ([#11141](https://github.com/jikig-ai/soleur/issues/11141)): 5 install blocks and a 6-column command table | P1 | [#2669](https://github.com/jikig-ai/soleur/issues/2669) | Not started |
| L14 | Rename "Uncategorized" H2 on /skills/ + add inline definition of "agentic engineering" | P2 | [#2670](https://github.com/jikig-ai/soleur/issues/2670) | Done |
| L15 | Add FAQ blocks to /getting-started/ and /vision/ | P2 | [#2671](https://github.com/jikig-ai/soleur/issues/2671) | Not started |
| L16 | Add "This week in Soleur" weekly summary lede to /changelog/ | P2 | [#2672](https://github.com/jikig-ai/soleur/issues/2672) | Not started |
| L17 | Reframe /community/ copy — "early builder community, small by design" | P2 | [#2673](https://github.com/jikig-ai/soleur/issues/2673) | Done |
| L18 | Expand homepage og:title beyond bare "Soleur" | P2 | [#2674](https://github.com/jikig-ai/soleur/issues/2674) | Not started |
| L19 | Primary-source the Amodei billion-dollar quote (replace Inc.com single-source) | P2 | [#2675](https://github.com/jikig-ai/soleur/issues/2675) | Not started |
| L20 | Remove redundant CSS preload in base.njk (preload + stylesheet duplication is no-op) | P2 | [#2710](https://github.com/jikig-ai/soleur/issues/2710) | Not started |
| L21 | Propagate Jean Deruelle byline across remaining blog entries (E-E-A-T consistency) | P2 | [#2807](https://github.com/jikig-ai/soleur/issues/2807) | Done |
| L22 | Add homepage meta description (CaaS + AI agents + solo founders — SERP CTR) | P2 | [#2808](https://github.com/jikig-ai/soleur/issues/2808) | Done |
| L23 | Investigate render-blocking css/style.css on homepage (LCP check first) | P3 | [#2809](https://github.com/jikig-ai/soleur/issues/2809) | Done |
| L24 | Drop non-spec twitter:image:width/height meta tags (low-impact cleanup) | P2 | [#3178](https://github.com/jikig-ai/soleur/issues/3178) | Not started |
| L25 | Citation monitoring tracker for AEO presence (recurring measurement, not ship-blocking) | P2 | [#3179](https://github.com/jikig-ai/soleur/issues/3179) | Done |
| L26 | Re-enable user-direct C4 diagram editing (`c4-edit` flag) once KB-edit-safety substrate is fixed — gated OFF; Concierge remains the only live KB writer in the interim | P2 | [#5419](https://github.com/jikig-ai/soleur/issues/5419) | Done |
| L27 | git-data LUKS cutover (#5274 Phase 3 / ADR-068): birth the git-data host (ADR-149 item 8 = #7025, re-armed by #8043 — fresh rung-2 rehearsal → evidence PR → banner PR → birth), resolve the single-ingress blocker (#6680), then the rsync-then-flag-flip cutover. **Legal-activation dependency:** Article 30 PA-36 is declared-not-live and the app-layer erasure boundary + class (ii) LIA (register item 13) must close BEFORE `GIT_DATA_STORE_ENABLED` flips — the published DPD §10.3(b) / T&C §14.1b statements become load-bearing at that flip; so must #8101 (the cutover copies `hooks/` and the wrappers assert the mapper device), or the first post-repoint push is unfenced. **Real-cutover preconditions:** #8211 (rebuild the cutover's real modes on real mechanisms — the dispatch is a read-only proof until then) and #8209 (evict the repo-secret-reachable credentials from `prd_terraform`), alongside #7226. **Key-release precondition:** keyward (#13620, ADR-341) releases the git-data LUKS key off-provider after authentication; it is built in slices (#13762 slice B, #13889 slice B-1b) ahead of the birth, so it is tracked here rather than as a separate Post-MVP row. Priority reflects #8043 (P1, `single-user incident`); #7025 is relabelled to match. | P1 | [#7025](https://github.com/jikig-ai/soleur/issues/7025), [#6680](https://github.com/jikig-ai/soleur/issues/6680), [#5274](https://github.com/jikig-ai/soleur/issues/5274), [#8211](https://github.com/jikig-ai/soleur/issues/8211), [#8209](https://github.com/jikig-ai/soleur/issues/8209), [#13620](https://github.com/jikig-ai/soleur/issues/13620) | In progress |
| L28 | Reconcile /ai-cmo/ cost figure ($240K title vs $290K meta vs ~$294K table) — growth audit 2026-10-05 | P2 | [#9499](https://github.com/jikig-ai/soleur/issues/9499) | Not started |
| L29 | One model-support claim across homepage, pricing, getting-started and vision (Claude-only vs Grok Build vs "model-agnostic") — growth audit 2026-10-05 | P2 | [#9500](https://github.com/jikig-ai/soleur/issues/9500) | Not started |
| L30 | One canonical Company-as-a-Service origin line across glossary, pillar and vision; replace weak glossary citation — growth audit 2026-10-05 | P2 | [#9501](https://github.com/jikig-ai/soleur/issues/9501) | Not started |
| L31 | Retire the plaintext Redis AOF backstop volume `hcloud_volume.inngest_redis` (encryption at rest, #6894 / ADR-142) before its non-extendable ledger exception expires 2026-10-22: detach, zero with read-back, destroy via a reviewer-gated dispatch; records converge only after the Hetzner API shows the volume gone | P2 | [#8285](https://github.com/jikig-ai/soleur/issues/8285), [#6894](https://github.com/jikig-ai/soleur/issues/6894) | Done — volume destroyed 2026-10-09 (PR A [#9784](https://github.com/jikig-ai/soleur/pull/9784), PR B [#9877](https://github.com/jikig-ai/soleur/pull/9877)) |
| L32 | Hold future-dated blog posts out of the build until their date (Eleventy preprocessor + daily scheduled `deploy-docs.yml` + future-date gate in `validate-seo.sh`) — 8 posts dated 2026-10-27 to 11-17 are live early; whole cause of the SEO 83→78 drop — growth audit 2026-10-26. Worse per growth audit 2026-11-02 ([#11837](https://github.com/jikig-ai/soleur/issues/11837)): still 8 future-dated posts, furthest 2026-12-03 (+31 days); gate must also hold `parked` posts and links to unpublished posts. Still open per growth audit 2026-11-16 ([#12796](https://github.com/jikig-ai/soleur/issues/12796)): 3 future-dated posts live (11-17, 11-19, 12-03), count fell only because dates passed. Per growth audit 2026-11-23 ([#13023](https://github.com/jikig-ai/soleur/issues/13023)): 1 left (12-03); must land before 12-03 or the next future-dated merge slips through. Per growth audit 2026-11-30 ([#13180](https://github.com/jikig-ai/soleur/issues/13180)): 12-03 post 3 days early; still no gate, and a future-dated merge is also an AEO Authority decay trigger. Per growth audit 2026-12-07 ([#13651](https://github.com/jikig-ai/soleur/issues/13651)): 0 future-dated posts only because the calendar passed; the parked 11-19 post is still built 18 days past its date; must land before the R-17/R-21 merges. Per growth audit 2026-12-21 ([#14470](https://github.com/jikig-ai/soleur/issues/14470)): still no gate; parked 11-19 post live 32 days past its date, 12-07 post live while its social posts are held. Per growth audit 2026-12-28 ([#14853](https://github.com/jikig-ai/soleur/issues/14853)): still no gate (no preprocessor in `eleventy.config.js`, no scheduled `deploy-docs.yml` run); 11-19 post 39 days past its date; SEO 78 for the 9th run, 83 once this lands | P0 | [#11132](https://github.com/jikig-ai/soleur/issues/11132) | Not started |
| L33 | Undo developer-register drift on / and /pricing/ ("coding harness", "ships as a plugin", `/soleur:go` in FAQ) — named revert trigger inside the hero CTA test window, review 2026-11-03 ([#9588](https://github.com/jikig-ai/soleur/issues/9588)) — growth audit 2026-10-26. Per growth audit 2026-11-16 ([#12796](https://github.com/jikig-ai/soleur/issues/12796)): review date 13 days past with no recorded outcome; trigger still met. Per growth audit 2026-11-23 ([#13023](https://github.com/jikig-ai/soleur/issues/13023)): 20 days past, still no outcome. Per growth audit 2026-11-30 ([#13180](https://github.com/jikig-ai/soleur/issues/13180)): 27 days past; scope widened to the hero paragraph's 5-tool list and "each harness" (R-1g). Per growth audit 2026-12-07 ([#13651](https://github.com/jikig-ai/soleur/issues/13651)): 34 days past; scope widened again to 3 homepage FAQ answers and their JSON-LD (R-1h). Per growth audit 2026-12-21 ([#14470](https://github.com/jikig-ai/soleur/issues/14470)): fixed in source by the 12-16 Segment B homepage rewrite ("Your AI Engineering Department"; 0 hits for harness/plugin); the rewrite also removed the homepage FAQ, now tracked in L45 | P0 | [#11133](https://github.com/jikig-ai/soleur/issues/11133) | Fixed in source — close after live check |
| L34 | Agentic-verification arc fixes before each spoke publishes: founder-problem titles/metas, 2+ external sources per post, own series entry in `pillars.js`, jargon pass — growth audit 2026-10-26. Per growth audit 2026-11-23: retitle window closed (all 9 titles now published), #11134 superseded by L40 | P1 | [#11134](https://github.com/jikig-ai/soleur/issues/11134), [#11135](https://github.com/jikig-ai/soleur/issues/11135), [#11136](https://github.com/jikig-ai/soleur/issues/11136) | Not started |
| L35 | Freshness honesty: block `last_updated` bumps without a facts-reviewed marker (7 pages re-dated 2026-10-22 over open defects); restore the missing 11-04 post OG image — growth audit 2026-10-26 | P2 | [#11138](https://github.com/jikig-ai/soleur/issues/11138), [#11137](https://github.com/jikig-ai/soleur/issues/11137) | Not started |
| L36 | One supported-tool list rendered from `_data/` everywhere, including FAQ and JSON-LD: `/getting-started/` names 6 (adds Google Antigravity CLI) while its own FAQ and 7 other pages name 5 — growth audit 2026-11-02 ([#11837](https://github.com/jikig-ai/soleur/issues/11837)) | P1 | [#11833](https://github.com/jikig-ai/soleur/issues/11833) | Not started |
| L37 | Post-level accuracy fixes: thin Antigravity announcement (no FAQ/CTA/outside link, 6 vs 8 departments), unscoped "102 vs nearly 700 automated checks", vendor-lock-in post "any model" overclaim — growth audit 2026-11-02 | P2 | [#11834](https://github.com/jikig-ai/soleur/issues/11834), [#11835](https://github.com/jikig-ai/soleur/issues/11835), [#11836](https://github.com/jikig-ai/soleur/issues/11836) | Not started |
| L38 | Commercial-page CTAs: both compare pages and the `/company-as-a-service/` + `/ai-agents-for-solo-founders/` pillars end on a Claude-Code-only terminal install command — replace with waitlist button + getting-started link — growth audit 2026-11-16 ([#12796](https://github.com/jikig-ai/soleur/issues/12796)) | P1 | [#12794](https://github.com/jikig-ai/soleur/issues/12794) | Not started |
| L39 | Post and compare-page fact checks: Devin compare never says Soleur runs inside Devin CLI and rests on an April 2025 price cut; Antigravity post unsourced link and Gemini model names; MVP post cites no outside source and does not name Gitleaks — growth audits 2026-11-09 / 2026-11-16 | P2 | [#12795](https://github.com/jikig-ai/soleur/issues/12795), [#12459](https://github.com/jikig-ai/soleur/issues/12459), [#12460](https://github.com/jikig-ai/soleur/issues/12460) | Not started |
| L40 | Founder hub post for the trusting-AI-work series ("Can You Trust What Your AI Team Says It Finished?", R-17) on the first date after 2026-12-03, plus a `trusting-ai-work` series box pointing at it — the 9 series titles are now published in developer register and can't be changed; also restarts publishing (21 days without a post, #8466 escalated to P1) — growth audit 2026-11-23 ([#13023](https://github.com/jikig-ai/soleur/issues/13023)). Per growth audit 2026-11-30 ([#13180](https://github.com/jikig-ai/soleur/issues/13180)): 28 days without a new post, queue empties 12-03; slot the hub post the week of 12-07. Per growth audit 2026-12-07 ([#13651](https://github.com/jikig-ai/soleur/issues/13651)): 35 days without a new post, nothing scheduled; hub post moved to the week of 12-14, and the only planned blog item (zone-move post-mortem, [#12989](https://github.com/jikig-ai/soleur/issues/12989)) needs a founder rewrite (R-24) | P1 | [#13020](https://github.com/jikig-ai/soleur/issues/13020), [#8466](https://github.com/jikig-ai/soleur/issues/8466), [#11136](https://github.com/jikig-ai/soleur/issues/11136) | Not started |
| L41 | Scope-claim accuracy: 7 legal pages list 4 supported tools (CLO review; point to the single list) and `/agents/` says agents are "trained" and run "within Claude Code" — growth audit 2026-11-23 | P2 | [#13021](https://github.com/jikig-ai/soleur/issues/13021), [#13022](https://github.com/jikig-ai/soleur/issues/13022) | Not started |
| L42 | Year rollover before 2027-01-01: drop "2026" from H2s/hero/body on 7 evergreen founder pages and roll year-modified seoTitles (R-20, first week of January, with fact review); publish a 2027 edition of the solo-founder AI tools guide since 5 published posts are locked to "2026" titles (R-21, week of 12-21) — growth audit 2026-11-30 ([#13180](https://github.com/jikig-ai/soleur/issues/13180)). Per growth audit 2026-12-28 ([#14853](https://github.com/jikig-ai/soleur/issues/14853)): escalated to P1 — 4 days to 2027-01-01, "2026" still in 5 evergreen seoTitles (`ai-agents-for-solo-founders`, `solo-founder-ai-stack`, `ai-cmo`, `claude-code-plugins`, `agentic-engineering`) | P1 | [#13177](https://github.com/jikig-ai/soleur/issues/13177), [#13179](https://github.com/jikig-ai/soleur/issues/13179) | Not started |
| L43 | 12-03 post never names the tool it describes (8 anonymous references) and skips its verified comparison source — name both tools once and link vendor docs (R21); smallest piece of the arc citation fix (#11135) — growth audit 2026-11-30 ([#13180](https://github.com/jikig-ai/soleur/issues/13180)) | P2 | [#13178](https://github.com/jikig-ai/soleur/issues/13178) | Not started |
| L44 | Proof and pointer accuracy: 12-09 trust-in-AI-work thread sends all 4 channel links to the developer-register homepage (links-only edit before 12-09, R-23); merged-PR proof stat in 3 undated hard-coded versions ("420+" x2, "hundreds"), replace with one dated build-computed count from `_data/githubStats.js`; `/ai-cto/` cost table labels the Soleur $216K benchmark as a fractional-CTO market rate and gives no Soleur price (fix in the 2026-12-21 core-page review) — growth audit 2026-12-07 ([#13651](https://github.com/jikig-ai/soleur/issues/13651)). Per growth audit 2026-12-21 ([#14470](https://github.com/jikig-ai/soleur/issues/14470)): `/ai-cto/` benchmark label fixed by the 12-16 rewrite (#13650 closable); 12-09 thread date passed; merged-PR stat still open | P2 | [#13648](https://github.com/jikig-ai/soleur/issues/13648), [#13649](https://github.com/jikig-ai/soleur/issues/13649), [#13650](https://github.com/jikig-ai/soleur/issues/13650) | In progress |
| L45 | Segment B content follow-through after the 12-16 repositioning: delete the banned "$95,000/mo" role-cost table + FAQ on `/ai-agents-for-solo-founders/` and check the positioning guard for the gap (P0, [#14463](https://github.com/jikig-ai/soleur/issues/14463)); restore a homepage FAQ + FAQPage in Segment B language ([#14468](https://github.com/jikig-ai/soleur/issues/14468)); name founder trigger problems on the homepage and link the orphaned Segment B posts as an `mvp-to-production` series ([#14464](https://github.com/jikig-ai/soleur/issues/14464)); distribute the 12-15/12-17 posts and publish the Lovable/Bolt, fractional-CTO and technical-cofounder pieces ([#14465](https://github.com/jikig-ai/soleur/issues/14465)); one definition of Soleur — retire "AI Organization" on `/getting-started/`, `/agents/`, 12-08 post ([#14466](https://github.com/jikig-ai/soleur/issues/14466)); compare pages, legacy footer guides and glossary stay under the Phase 4 Segment B pass [#14001](https://github.com/jikig-ai/soleur/issues/14001) — growth audit 2026-12-21 ([#14470](https://github.com/jikig-ai/soleur/issues/14470)). Per growth audit 2026-12-28 ([#14853](https://github.com/jikig-ai/soleur/issues/14853)): both P0s still live; Lovable/Bolt (12-22) and fractional-CTO (12-24) posts shipped and were distributed (LinkedIn Company 401, #13193), 12-15 thread still stale and 12-17 checklist has no distribution file; the 5 posts now link each other but none links `/ai-cto/` (SEO-21); new P1 — `/ai-cto/` FAQ says a human CTO is not needed "to keep your product running", contradicting the 12-24 post ([#14851](https://github.com/jikig-ai/soleur/issues/14851)); the 12-21 homepage FAQ draft now breaks the 12-25 spending-limit ban (use the corrected R-29) | P0 | [#14463](https://github.com/jikig-ai/soleur/issues/14463), [#14468](https://github.com/jikig-ai/soleur/issues/14468), [#14464](https://github.com/jikig-ai/soleur/issues/14464), [#14465](https://github.com/jikig-ai/soleur/issues/14465), [#14466](https://github.com/jikig-ai/soleur/issues/14466), [#14851](https://github.com/jikig-ai/soleur/issues/14851) | In progress |
| L46 | Segment B citation and fact accuracy: `/ai-cto/` lost its Built In/PayScale cost sources, has no cost number, says "Many founders" during a 3-5 tester beta, and has no fractional-CTO answer; the 12-15 and 12-17 founder posts cite no outside source; 12-07/12-08/12-09 posts still say "waitlist" and "full AI team" (facts-only refresh) — growth audit 2026-12-21 ([#14470](https://github.com/jikig-ai/soleur/issues/14470)). Per growth audit 2026-12-28 ([#14853](https://github.com/jikig-ai/soleur/issues/14853)): unchanged; the new 12-22 Lovable/Bolt and 12-24 fractional-CTO posts also cite no outside source or cost figure and the Lovable post misses "maintain my Lovable app" ([#14852](https://github.com/jikig-ai/soleur/issues/14852)) | P2 | [#14469](https://github.com/jikig-ai/soleur/issues/14469), [#14467](https://github.com/jikig-ai/soleur/issues/14467), [#14852](https://github.com/jikig-ai/soleur/issues/14852) | Not started |
| L47 | Native Mistral Vibe (`v3.2.9+`, Agent Plugins 1.0) local CLI harness adapter *(named `#13980` soft-freeze exception, CTO-owned, secondary local CLI surface off Phase 4 Segment B critical path; supersedes `#9650`, decoupled from `#9648`)* — PR [#14815](https://github.com/jikig-ai/soleur/pull/14815) landed dark (`ADR-359` `adopting`) with zero public support claims and zero Jikigai-billed Mistral credentials/runs (`#14491` D10); public docs & dev-channel announcement ([#14821](https://github.com/jikig-ai/soleur/issues/14821)) blocked on live operator-keyed `SHAPE-NOTE.md` §7.1.6 capture (§7.1.2/§7.1.3), `ADR-359` `accepted`, `soleur:legal:clo` copy sign-off, and [#11833](https://github.com/jikig-ai/soleur/issues/11833) (`L36`) alignment | P3 | [#14819](https://github.com/jikig-ai/soleur/issues/14819), [#14821](https://github.com/jikig-ai/soleur/issues/14821) | Dark-launched (PR [#14815](https://github.com/jikig-ai/soleur/pull/14815) merged 2026-12-28; `ADR-359` `adopting`; [#14821](https://github.com/jikig-ai/soleur/issues/14821) blocked) |

#### Competitive-Parity Bets (vs Viktor)

Surfaced 2026-05-30 from benchmarking against **Viktor** (multi-player enterprise AI agent — see `competitive-intelligence.md`). Viktor's positioning exposes five capability gaps. These are phased bets, **not** committed scope — they revisit after Phase 4 validation.

**ICP guardrail:** Soleur's ICP is the solo non-technical founder, a distinct market from Viktor's 50-person enterprise team. Do **not** over-rotate to enterprise multi-player. CP1/CP2 serve the *current* solo-founder ICP and are the near-term wins; CP4/CP3 are the up-market expansion path; CP5 (multi-player RBAC) is a strategic bet only if/when Soleur moves from solo founders to teams.

**Sequencing:** CP1 → CP2 (security/HITL first, so any new external surfaces inherit those guardrails) → CP4 (business-SaaS connectors) → CP3 (business automations, unlocks once CP4 lands) → CP5 (only on up-market trigger).

| # | Bet | Priority | ICP fit | Issue | Status |
|---|-----|----------|---------|-------|--------|
| CP1 | Runtime untrusted-data classification (indirect prompt-injection defense) — heuristic annotation of fetched web content (scorer: WebFetch only, ADR-287; static data-only framing also on six GitHub read tools, the Workstream board read tool and every Inngest cron spawn, #10194); not yet a defense: flags off in prd, no out-of-sample numbers; LLM tier conditional on measured recall | P1 | Near-term (current ICP) | [#4671](https://github.com/jikig-ai/soleur/issues/4671) | In progress (WebFetch slice, flags off in prd) |
| CP2 | Structured human-in-the-loop approval queue for write/send actions (batched, reviewable — better than per-call CLI prompts for non-technical operators) | P2 | Near-term (current ICP) | [#4672](https://github.com/jikig-ai/soleur/issues/4672) | Not started |
| CP3 | Cross-system scheduled business automations (business-process crons beyond infra/dev) | P2 | Unlocks with CP4 | [#4674](https://github.com/jikig-ai/soleur/issues/4674) | Not started |
| CP4 | Business-SaaS integration breadth (Slack/Gmail/Asana-class MCP connectors for cross-silo orchestration) | P3 | Strategic (up-market) | [#4673](https://github.com/jikig-ai/soleur/issues/4673) | Not started |
| CP5 | Multi-player identity & RBAC for Soleur operators (operator identity, per-seat scopes, audit trail) | P3 | Strategic (up-market trigger) | [#4670](https://github.com/jikig-ai/soleur/issues/4670) | Not started |

**Defend, don't chase:** Soleur already matches or beats Viktor on two of its four pillars — git-committed compounding memory (auditable/portable vs vendor-locked) and Doppler/OIDC credential vaulting. These are differentiators to surface in messaging, not gaps to close.

---

## Not Yet Specified

Known work lives in one of four places: a phase row, Post-MVP / Later, Not Yet Specified, or Out of Scope. Work in none of them, with no issue, was forgotten. An open issue with no milestone is not forgotten; it is unsorted until placed.

Work we expect to need, whose question we cannot yet write down precisely. When the question becomes clear, the entry becomes an issue (and a table row if it is a phase item or a Post-MVP highlight). Rules live in the product-roadmap skill.

*Nothing recorded yet. The roadmap workshop adds entries.*

---

## Out of Scope

Work ruled out of this roadmap. Each line links an issue closed as not planned and says why. Changed your mind? Open a new issue rather than reopening the old one.

*Nothing recorded yet. The roadmap workshop adds entries.*

---

## Pricing

**Model (Segment B):** No public prices during beta. Commercial terms are agreed per partner under three principles: (1) monthly AI CTO plan with bundled work, (2) approval-gated metered engineering execution only after founder approval, pausing new billable work once your monthly spending limit is reached until you approve raising it, and (3) third-party infrastructure billed directly in the founder's own accounts with zero pass-through billing from Soleur. Customer-BYOK exceptions under row `4.4a` (`#14404` PR D) are stop-new-requests accounts billed directly by the upstream model provider for all dispatched, in-flight, and late-reported usage. The legacy `$49/$149/$499` BYOK tiers are retired from public positioning and migrate in Wave 3.

| Gate | Criteria | Status |
|------|----------|--------|
| Acceptance test proven | 3–5 true Segment B design partners pass the end-to-end takeover acceptance test | Not started |
| Managed unit economics verified | Direct COGS (inference + sandbox + observability + retries + shadow-priced human hours) measured at 100% credit redemption (`finance/cost-model.md`) | Not started |
| Willingness-to-pay validated | 3+ design partners convert to paid monthly terms under the 3-part model | Not started |
| Spend governance live | Internal reservation-aware credit/spend-limit ledger, reservation-aware stop-new-requests spend-limit enforcement (fail-closed on unknown exposure), and persistent kill switch deployed (Wave 3) | Not started |
| Legal & tax gates cleared | French-counsel MSA/ToS v3, Customer DPA, Anthropic ZDR, and EU/US tax treatment confirmed (Wave 3) | Not started |

Full analysis: `knowledge-base/product/pricing-strategy.md`.

---

## Immediate Actions

| Action | Owner | Deadline | Notes |
|--------|-------|----------|-------|
| Decide Plausible Analytics (keep at EUR 9/month or switch to Cloudflare Web Analytics) | COO | 2026-03-24 | Trial expires tomorrow |
| Create `knowledge-base/finance/cost-model.md` | CFO/budget-analyst | Shipped 2026-04-23 (#2835) | Partial — Gate #4 affordability dimension closed; buildability remains open. |

---

## Dependencies

| This roadmap depends on | Path | Why |
|------------------------|------|-----|
| Business validation | `knowledge-base/product/business-validation.md` | Segment B `HYPOTHESIS` validation plan, design-partner acceptance criteria, ICP definition |
| Competitive intelligence | `knowledge-base/product/competitive-intelligence.md` | Tier 0 threats, pricing anchors, differentiation |
| Pricing strategy | `knowledge-base/product/pricing-strategy.md` | Pricing gates, tier structure, competitive pricing |

---

## Review Cadence

Weekly CPO review (every Monday). Pre-product-market-fit: the landscape changes faster than a month allows.

- **Weekly:** Review phase progress. Update statuses. Re-assess priorities based on user signal.
- **After each beta cohort:** Update validation findings. Adjust Phase 3 scope.
- **Quarterly:** Full roadmap revision. Cross-reference with competitive intelligence and marketing strategy.

Next review: 2026-12-14 (weekly Monday CPO review; refreshed 2026-12-12 for Segment B realignment `#13980`).

---

*Generated: 2026-03-23. Domain review: CTO, CLO, CFO, CMO (2026-03-23). Milestone audit: 2026-04-03. CPO weekly review: 2026-04-06. Status sync from GitHub milestones: 2026-04-10. CPO weekly review + status sync: 2026-04-13. Growth audit intake: 2026-04-18 (12 issues: 1 to Phase 3, 8 to Marketing Gate, 3 to Post-MVP). Growth audit intake: 2026-04-19 (17 issues: 1 P0 to Phase 3 infra, 1 P0 + 6 P1 to Marketing Gate M26-M32, 9 P2 to Post-MVP L11-L19). Growth audit intake: 2026-04-21 (6 issues: 5 to Marketing Gate M33-M37, 1 to Post-MVP L20). Growth audit intake: 2026-04-22 (6 issues: 3 to Marketing Gate M38-M40 for P1 inline fixes, 3 to Post-MVP L21-L23 for P2/P3 hygiene; 3 pillar issues #2559/#2561/#2712 already in Phase 4; 4 Post-MVP items #2556/#2558/#2669/#2670 already in L7-L14). Sources: business-validation.md (2026-03-12), competitive-intelligence.md (2026-03-12), pricing-strategy.md (2026-03-12), brand-guide.md (2026-02-21). Workshop conducted via /soleur:product-roadmap skill. Finance cost model reconciled 2026-04-23 (#2835) — CFO burn figure corrected from stale EUR 35-44 (~10× underestimate) to R&D/COGS split (~$81/mo product COGS, ~$491/mo all-in). CPO weekly review 2026-05-04: bidirectional gate audit — 30 stale statuses corrected (Phase 3 features 3.22-3.28, Marketing Gate M5/M12-M16/M26-M40, Multi-User Readiness MU1-MU3); milestone counts synced; #2625 added to Phase 5 table; 35 no-milestone issues flagged (see #3161). Growth audit intake: 2026-05-04 (15 issues: 13 P1 to Marketing Gate M41-M53 — 4 content fixes #3165-#3168, 3 AEO #3169-#3171, 3 SEO #3172-#3174, 3 pillars/cluster #3175-#3177; 2 P2 to Post-MVP L24-L25 — twitter meta cleanup #3178, citation monitoring #3179). Growth audit intake: 2026-05-18 (4 issues all to Marketing Gate M54-M57: 3 P1 #3993/#3994/#3995 content + AEO Presence fixes, 1 P2 #3996 homepage `<details>` promotion — provisional Phase 4 assignment validated, all four are pre-recruitment positioning blockers). CPO weekly review 2026-05-18: 9 stale statuses corrected (M17-M22 "Not started"→Done, 4.10 "Not started"→Done); milestone counts synced (P3: 2/170, P4: 59/78, Post-MVP: 550/745); #3244 (Command Center runtime) added as row 3.29; Marketing Gate tally updated to 35/53 closed. Growth audit intake: 2026-05-25 (6 P1 issues all to Marketing Gate M58-M63: 2 content title/meta rewrites #4405/#4406, 1 sitewide SEO meta descriptions #4407, 2 comparison pages #4408/#4409, 1 AEO summary+citations #4410 — all pre-recruitment positioning blockers, gate clause extended to M58-M63). CPO weekly review 2026-05-25: 5 stale statuses corrected — row 3.29 (#3244 "In progress"→Done), MU4 (#4229 "In-progress"→Done), Phase 5 stale note removed; milestone counts synced (P3: 1/174, P4: 62/81, Post-MVP: 566/838); 98 no-milestone issues flagged for triage. Competitive intake 2026-05-30: benchmarking against Viktor (multi-player enterprise agent) surfaced 5 capability gaps — added as Post-MVP "Competitive-Parity Bets (vs Viktor)" CP1-CP5 (#4671 injection defense P1, #4672 approval queue P2, #4674 business automations P2, #4673 SaaS breadth P3, #4670 multi-player RBAC P3); Post-MVP count 566→571; ICP guardrail documented (do not over-rotate to enterprise multi-player). Companion competitive-intelligence.md updated with Viktor Tier 3 profile. CPO weekly review 2026-06-08: 30 stale statuses corrected — Phase 3 milestone counts synced (0/175, QA Gate #2108 closed 2026-05-26); Phase 4 counts synced (32/127); Marketing Gate complete (all M1-M63 closed, gate cleared — M3/M23-M25/M41-M63 status corrected to Done); MU4.1 PR-B (#4508) confirmed merged; Post-MVP counts synced (576/1003). Marketing Gate clearance enables recruitment outreach (4.1 trigger met). CPO weekly review 2026-06-08 (scheduled cron audit): 1 STALE_STATUS corrected — Post-MVP closed count 1003→1007 (4-issue drift from issues closed after prior sync); 1 stale issue closed (#3230, superseded by subsequent CPO reviews); 0 MISSING_ISSUE, 0 EMPTY_MILESTONE violations found; Phase 4 (32/127) and Phase 5 (6/0) counts verified clean. Stale issues flagged for human review: #2626 (needs-attention, 40 days — finance cost model telemetry period elapsed), #2846 (45 days, deferred code review), #2676 (45 days, cgroup accounting), #2640 (35 days, isolation check promotion). CPO weekly review 2026-06-30 (scheduled cron audit): 1 STALE_STATUS corrected — row 4.1a (#2073 listicle outreach closed 2026-06-15) "Not started"→Done; milestone counts synced (P4: 41/152, Post-MVP: 632/1212); 7 priority-label mismatches flagged for human review (#1439/#1440/#1441/#1442/#1443/#673/#2719 roadmap-P1 vs GitHub priority/p2-medium); 1 stale P1-high issue flagged for human review (#3814, 45+ days, Sentry integration); 0 MISSING_ISSUE, 0 EMPTY_MILESTONE violations; next review 2026-07-07. CPO weekly review 2026-07-06 (scheduled cron audit): 5 of 7 priority-label mismatches self-resolved (#1439-#1443 relabeled priority/p1-high 2026-06-30, matching roadmap P1); #673 and #2719 remain priority/p2-medium vs roadmap P1, re-flagged for human review. 11 STALE_STATUS violations found and corrected in Post-MVP table — L4/L5/L6/L7 (#2071/#2072/#2074/#2075, closed since 2026-04-13, ~84 days undetected) and L14/L17/L21/L22/L23/L25/L26 (#2670/#2673/#2807/#2808/#2809/#3179/#5419) all "Not started"→Done. Milestone counts synced (Phase 4: 43/160, Post-MVP: 710/1283 — +78 open/+71 closed since 2026-06-30). 0 MISSING_ISSUE, 0 EMPTY_MILESTONE violations. Stale (30+ days) issues flagged for human review, none closed (all carry `blocked`/`do-not-autoclose` labels or P1 priority, or lack confirmed 14-day comment inactivity): #2004 (84d, agent work visualization), #2676/#2846 (73d), #2640 (63d), #3691 (54d), #3814 (51d, P1-high, protected from closure), #3416/#3414/#3204 (42d, do-not-autoclose), #673/#2719/#3117/#3106/#3789/#4815/#2841/#2599-#2603 (34d). Next review 2026-07-13. Roadmap update 2026-11-18: row 4.6 cites epic #9842; added rows 4.6a (#12517) and 4.6b (#12601); Current State refreshed; 3.30 marked Done, 4.1 at 2 of 10, 4.13 overdue, 4.14 status updated; finances re-anchored to cost-model.md@2026-11-16. Segment B realignment 2026-12-12 (#13980): added row 4.0 and Program Governance (soft freeze, Linear-plans/GitHub-executes #14004, parked marquee track, ADR-030 Approach A); realigned Phase 4 rows 4.1–4.5 and exit criteria to 10–17 readiness assessments → 3–5 Segment B design partners (excluding Skouer & Network Sealant as non-ICP learning exceptions); re-anchored finances to cost-model.md@2026-12-12 ($380.74/mo active fixed COGS, >=$1,320.59/mo all-in floor, BYOK model void for Segment B). Named #13980 soft-freeze exception recorded 2026-12-28: Mistral Vibe v3.2.9+ local CLI harness adapter (PR #14815 merged dark, tracked in #14819, ADR-359 adopting, zero public claims, zero Jikigai-billed Mistral credentials/runs per #14491 D10; follow-up #14821 tracked in Post-MVP / Later row L47).*
