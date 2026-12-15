---
last_updated: 2026-12-12
last_reviewed: 2026-12-12
owner: CMO
status: deferred
---

# Deferred Company-as-a-Service Content Queue Rows (Ref #13980)

These topic rows were moved verbatim out of `knowledge-base/marketing/seo-refresh-queue.md` in Wave 0 of the Segment B ICP & MVP realignment (`Ref #13980`, CTO Rulings 3 & 5). They are deferred until Phase 2+ Company-as-a-Service vision content resumes and are NOT read by `cron-content-generator.ts`.

## Moved from Priority 2: New Pages

### 2.1 Comparison Pages

| Page | Target Keywords | Search Intent | Priority | Status |
|------|----------------|---------------|----------|--------|
| **Soleur vs. Cursor** | soleur vs cursor, cursor automations vs soleur | Commercial | P1 | **PUBLISHED** (2026-03-19). Addresses Automations + Marketplace. |

### 2.2 Pillar Content Pages

| Page | Target Keywords | Search Intent | Priority | Status |
|------|----------------|---------------|----------|--------|
| **Why Most Agentic Tools Plateau** | agentic engineering, compound knowledge | Informational | P1 | **PUBLISHED** (SAP 4.8/5.0) |

### 2.3 Infrastructure Pages

| Page | Purpose | Priority | Status |
|------|---------|----------|--------|
| **Blog index** (/blog/) | Blog listing page | P0 | **DONE** |
| **About/Founder page** | E-E-A-T authority page with credentials, social links, company details | P1 | NEW -- Gap 11. Month 1. |
| **FAQ sections on all pages** | Structured FAQ content for AI engine consumability. Target: 15/15 pages (currently 3/15). | P1 | In progress (3/15 done) |
| **Page-specific OG images** | Unique social share images per blog post for improved CTR | P2 | NEW -- from 2026-03-17 SEO audit. Month 3. |

## Moved from Stale Comparison Pages Flagged for Regeneration (2026-03-12)

| Page | Status | Reason | Priority |
|------|--------|--------|----------|
| **Soleur vs. Cursor** | Stale (if exists) / Create | Cursor shipped Automations (event-driven agents), 30+ marketplace plugins, cloud agents with computer use, built-in automation memory. March 5, 2026. The "Cursor is engineering-only" framing is no longer sufficient -- Cursor is now an agent platform. | P1 |
| **Soleur vs. Anthropic Cowork** | Stale (if exists) / Create | Microsoft Copilot Cowork launched March 9 powered by Anthropic Claude. Dual distribution surface (Anthropic direct + Microsoft 365). Must address the Microsoft partnership and expanded enterprise connectors. | P1 |
| **Soleur vs. Notion Custom Agents** | Stale (if exists) / Update | Notion added MiniMax M2.5 support (10x cheaper, March 3). Beta ended May 3; credit pricing ($10/1,000 credits) live since May 4. Update with credit-based pricing analysis. | P2 |
| **Soleur vs. OpenAI Codex** | Create | GPT-5.4 with native computer-use (March 5). Codex Security agent launched (March 6) -- first domain expansion beyond coding. If OpenAI adds more domain agents, Codex becomes a Tier 0 threat. | P3 |
| **Soleur vs. Replit Agent** | Update (if exists) | Agent 4 launched. Parallel agents, ChatGPT integration, $400M Series D at $9B valuation. $20-100/month tiered. | P3 |

## Moved from Stale Comparison Pages Flagged for Regeneration (2026-06-08)

| Page | Status | Reason | Priority |
|------|--------|--------|----------|
| **Soleur vs. NanoCorp** | **Create** | NanoCorp (`nanocorp.so`, Phospho/YC) is a Tier 3 autonomous-CaaS competitor with no comparison page. Differentiators: founder-in-the-loop, 8 domains vs. narrow GTM engine, **ads "Coming Soon" not live**, $30/mo + 20% withdrawal fee. Target: "soleur vs nanocorp", "autonomous AI company", "nanocorp alternative". Flag self-reported ARR as unverified/contradictory. | P2 |
| **Soleur vs. Notion Custom Agents** | Stale — Update | **Paywall completed:** Custom Agents now **Business/Enterprise-only**, $10/1,000 credits (free beta ended May 3). Add the "founders priced out of free/Plus Notion agents" angle — Soleur's ICP eviction window. | P2 |
| **Soleur vs. Cursor** | Stale — Update | **Composer 2.5 (May 18)**: frontier-quality at ~1/10 cost/token. Six-tier pricing (Hobby/Pro/Pro+/Ultra/Teams/Enterprise). Refresh benchmarks + pricing; keep "engineering-only vs. 8-domain organization." | P3 |
| **Soleur vs. OpenAI Codex** | Create / Update | Codex is now a Tier 0 threat with **Sites** (deploy websites/apps), multi-agent, memory, 90+ plugins, scheduled tasks; $100/mo Pro 5x. If a page exists, it must move from "engineering-only." | P3 |
| **Soleur vs. Tanka** | Stale — Update | Tanka **open-sourced EverMemOS**. Sharpen differentiation: open memory-engine ≠ Soleur's git-tracked, founder-readable, lifecycle-tied cross-domain KB. | P3 |
| **Soleur vs. CrewAI** | Stale — Update | Add scale/funding context: 47.8k stars, 27M+ PyPI downloads, ~2B executions, $18M Series A. Honest "framework vs. ready-made organization" framing holds. | P3 |
| **Best Claude Code Plugins 2026** | Stale — Update | Official marketplace grew 101 → **186 plugins** (June 7). `alirezarezvani/claude-skills` now **337 skills / 5,200+ stars / 12+ tools**. Ensure Soleur's positioning vs. the largest skill library is current. | P3 |

## Moved from Stale Comparison Pages Flagged for Regeneration (2026-12-01)

| Page | Type | Reason | Priority |
|------|------|--------|----------|
| **Soleur vs. Cursor** (`plugins/soleur/docs/pages/compare-soleur-vs-cursor.njk`, `/compare/soleur-vs-cursor/`; blog twin `blog/2026-03-19-soleur-vs-cursor.md`) | H + F | **F:** `:90` "as of June 2026" Cursor prices; AEO audit (2026-11-30) requires re-check **by 2026-12-31**; CI carries Composer 2.5 / six-tier pricing from 2026-06-08. **F (#7179):** "Cursor reached ~$1B ARR" stated as fact on this page and in the blog FAQ ($2B+ there, conflicting) -- attribute in-sentence or use funding/valuation. **H:** FAQ at `:121` and JSON-LD `:191` say "your own Claude API key" (use "your own model provider account", #9111); Cursor framed purely as an alternative while Cursor is now a partial Soleur harness. Add "use Soleur inside your agent" framing without claiming full Cursor support. | **P1** |
| **Soleur vs. Devin** (`pages/compare-soleur-vs-devin.njk`; blog twin `blog/2026-04-21-soleur-vs-devin.md`) | H + F | **H:** comparison matrix row at `:74` reads "Partial (runs in your Claude Code environment)" -- contradicts the intro (`:38`) that already lists Devin CLI and the other harnesses, and implies Claude-Code-only. Devin/Cognition is now a host (Devin CLI harness) as well as a competitor; reframe as complementary. **F:** the $20/month Devin price anchor and Windsurf 2.0 / embedded-Devin claims date from 2026-06-08. | **P1** |
| **Soleur vs. OpenAI Codex** (no page exists) | H | Codex is a Tier 0 "Critical" threat and now a Soleur harness (`$soleur:<skill>`, `spawn_agent`). The queue's earlier "Create" rows (2026-03-12, 2026-06-08) framed it purely as a competitor and "engineering-only". Create as a "run Soleur inside Codex vs. Codex alone" page, not a pure alternative page. Re-verify Codex plans/pricing first (Pro 5x/20x, token billing, Sites) -- all June-dated. | P2 |
| **Soleur vs. Anthropic Cowork** (`blog/2026-03-16-soleur-vs-anthropic-cowork.md`, updated 2026-05-21) | H + F | **H:** the page predates multi-harness and 5 Claude Code/Cursor/Codex/Devin mentions need a check for Claude-Code-only implication; Cowork and Copilot are not hosts, so the contrast "same memory in whichever agent you use" now holds. **F:** Cowork connector list (Feb 24) and Copilot Cowork status unverified since 2026-06-08. | P2 |
| **Soleur vs. Paperclip** (`blog/2026-03-31-soleur-vs-paperclip.md`, updated 2026-07-20) | H + F | **H:** Paperclip BYO-agents (Claude, Codex, Gemini, OpenClaw) vs. Soleur now on 7 harnesses -- 9 harness-name mentions need an audit for "Claude Code only" phrasing. **F:** "74,000+" stars soft floor is 4+ months old; re-check via the GitHub API. | P2 |
| **Soleur vs. Notion Custom Agents** (`blog/2026-03-17-soleur-vs-notion-custom-agents.md`) | F (+H) | Notion paywall (Business/Enterprise-only, $10/1,000 credits) was an open update item from the 2026-06-08 block and the page is still not confirmed refreshed. Add the "git repo you take across supported harnesses" no-lock-in contrast (public copy names five: Claude Code, Grok Build, Codex, Devin CLI, OpenCode). Re-verify pricing. | P2 |
| **Soleur vs. Polsia** (`blog/2026-03-26-soleur-vs-polsia.md`, updated 2026-07-20) | F | Last corrected 2026-07-20; $30M at $250M and $49 + 20% rev-share are 5+ months old. Keep ARR/customer counts attributed (contradictory, unverified). Add the harness-portability contrast (Polsia state lives on its platform). | P3 |
| **Soleur vs. Tanka** (`blog/2026-05-05-soleur-vs-tanka.md`) | F | EverMemOS open-source and pricing (free <50, Plus $29, Pro $199) from 2026-06-08; open item from that block. | P3 |
| **Soleur vs. CrewAI** (`blog/2026-05-07-soleur-vs-crewai.md`) | H + F | **H:** line 77 "Claude Code plugin" and "Claude API credits" imply Claude-Code-only; reword to the seven-harness reality (public names only) and "your model provider credits". **F:** 47.8k stars / $18M Series A figures dated April-June. | P3 |
| **Soleur vs. NanoCorp** (no page exists) | F | Still a "Create" item from 2026-06-08. NanoCorp metrics are contradictory/unverified; do not create until figures can be re-verified. | P3 (blocked on verification) |
| **Best Claude Code Plugins 2026** (blog) | H + F | Plugin counts (186 official, claude-skills 337) are June figures; alirezarezvani's "12+ tools" vs. Soleur's multi-harness support (public copy names five: Claude Code, Grok Build, Codex, Devin CLI, OpenCode) must be restated. Avoid framing Soleur as a Claude-Code-only plugin. | P3 |

**Original sequencing note (deferred with the 11 rows above, Ref #13980):** (1) Cursor and Devin pages now (both are in the AEO audit sample; the Cursor price re-check deadline is 2026-12-31). (2) Re-verify competitor figures before regenerating anything: the CI report warns not to use Tier 3 metrics in comparison pages until re-checked with web access. (3) H-type edits (harness framing) need no external data and can proceed immediately.
