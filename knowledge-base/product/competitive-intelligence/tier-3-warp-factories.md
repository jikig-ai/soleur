---
title: Warp Factories & Open Factory Spec (warpdotdev/open-factory-spec) — Tier 3 detail
competitor: Warp Factories
tier: 3
last_updated: 2026-12-11
publishable: internal
---

# Warp Factories & Open Factory Spec (`warpdotdev/open-factory-spec`) — Tier 3 detail

Part of the [Competitive Intelligence index](../competitive-intelligence.md). Dated record — index links are the live set; this shard is append-only.

## Targeted addition

**[2026-12-11 targeted addition — Warp Factories & Open Factory Spec (`warpdotdev/open-factory-spec`)]** Added a **Tier 3 row** for **Warp Factories** following Warp's 2026-12-11 release of the MIT-licensed **Open Factory Spec (`v0.1`, 596★, 35 forks on launch day)**. Warp Factories is an **enterprise / DevTools software-factory infrastructure platform targeting engineering teams of 10+ engineers** ("Measurement > Vibes", demo-gated early access for Factories, multi-harness Oz cloud environments in beta running Claude Code, Codex, and Warp Agent). It is **not a same-ICP competitor to Soleur Segment B**: Warp sells DIY factory infrastructure and factory-as-code blueprints to platform engineering teams, whereas Soleur operates the AI Engineering Department for `<=5`-person non-technical SaaS founders.

Evaluation verdict across all four executive leaders (CTO, CPO, CMO, CLO — full record in `knowledge-base/project/brainstorms/2026-12-11-factory-loop-orchestrator-and-workflows-brainstorm.md`):

1. **Architectural overlap (~25–30%, authoring layer only):** OFS `v0.1` defines a declarative repo-native manifest (`factory.yaml`, `blueprint` stages/semantic transitions/human `gates`, `workers/<name>/worker.md` with 1 `foreman` + specialists, `skills/`, `automations/`, `runners/`, `webhooks/`, `scorers/`, `benchmarks/`, plus `x-*` extensions). It omits every runtime/trust layer Soleur's Segment B Wave 3 needs: multi-tenant isolation, trusted-worker/untrusted-sandbox boundary, pre-LLM secret/PII redaction, real-time credit/cap ledger + kill switch, off-hot-path WORM audit logging, canonical KB memory, and tenant deploy planes.
2. **Do NOT build an OSS OFS runtime:** Violates Epic `#13980`'s off-ICP soft freeze ahead of the Jan–Feb 2027 funding gate, targets Warp's 10+ engineer buyer instead of Segment B founders, kingmakes a competitor's single-vendor `v0.1` spec (MIT has no express patent grant; Warp owns the roadmap and mark), collides with Soleur's BSL 1.1 / CLA boundaries, and isn't even uncontested on Day 1 (`vosbek/glass-factory` and `azweb76/ai-forge` already launched on 2026-12-11, both 0★).
3. **One mechanic worth cherry-picking post-pilot:** OFS's `scorers/<slug>/scorer.md` (LLM-as-a-judge rubrics with `labels`, `passingScore`, `samplingRate`) and `benchmarks/<suite-slug>/` (tasks pinned to 40-char Git commit SHAs across model/harness matrices) — design a seam now in `eval-harness/` and build post-Pilot #1–3 once pilot telemetry shows where model tiering saves COGS.

Targeted single-entry addition; `last_reviewed` on the index left at `2026-07-04`.

## Matrix detail (overlap-matrix Differentiation cell)

**Open infrastructure for software factories (`warp.dev/factories`) + MIT Open Factory Spec `v0.1` (`warpdotdev/open-factory-spec`, 596★ / 35 forks on 2026-12-11).** Declarative `factory.yaml` blueprints (stages, semantic `when` transitions, human `gates`), `foreman` + specialist workers, `SKILL.md` skills, automations/webhooks, Linux/macOS/Windows cloud runners, LLM-as-a-judge `scorers/`, and SHA-pinned `benchmarks/`. Cloud platform ("Oz" cloud agents) runs Claude Code, Codex, and Warp Agent in beta; Enterprise adds BYOLLM (Bedrock/Vertex), self-hosted Docker/K8s runners, secret redaction, auditability, cross-harness agent memory (Research Preview), and white-glove implementation for 10+ engineer orgs. Pricing (`warp.dev/pricing`, verified 2026-12-11): **Free $0/mo** (BYO API keys for individuals/orgs `<=10` employees, limited cloud agents); **Build $20/mo** (`$18/mo` annual, `$20` API-rate usage + team spend cap); **Max $200/mo** (`$200` usage); **Business $50/user/mo** (up to 25 seats, SAML SSO, admin controls, BYO keys `>10` employees); **Enterprise Custom** (BYOLLM, self-hosted runners, autonomy controls, analytics API). Warp claims ZDR with contracted model providers.

*(The live Convergence-risk read stays in the index matrix row.)*
