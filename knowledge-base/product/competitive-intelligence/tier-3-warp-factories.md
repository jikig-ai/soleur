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

Evaluation verdict across all four executive leaders (CTO, CPO, CMO, CLO — full record in `knowledge-base/project/brainstorms/archive/20261212-173529-2026-12-11-factory-loop-orchestrator-and-workflows-brainstorm.md`):

1. **Architectural overlap (Moderate — authoring layer only; evidence classified by provenance):**
   - **Verified specification capability (`warpdotdev/open-factory-spec` v0.1, MIT):** Declarative repo-native manifest (`factory.yaml`, `blueprint` stages/semantic transitions/human `gates`, `workers/<name>/worker.md` with 1 `foreman` + specialists, `skills/`, `automations/`, `runners/`, `webhooks/`, `scorers/`, `benchmarks/`, plus `x-*` extensions). The *specification* omits runtime multi-tenant isolation, trusted-worker/untrusted-sandbox boundaries, pre-LLM secret/PII redaction, spend-cap ledgers, WORM audit logging, canonical KB memory, and tenant deploy planes.
   - **Vendor-claimed commercial capability (`warp.dev/factories`, `warp.dev/pricing`):** Warp's commercial Enterprise platform advertises secret redaction, auditability, autonomy controls, BYOLLM (Bedrock/Vertex), self-hosted runners, cross-harness agent memory (Research Preview), and ZDR.
   - **Independently validated capability:** None yet (demo-gated early access / beta as of 2026-12-11; re-verify before citing commercial security claims externally).
2. **Do NOT build an OSS OFS runtime:** Violates Epic `#13980`'s off-ICP soft freeze ahead of the Jan–Feb 2027 funding gate, targets Warp's 10+ engineer buyer instead of Segment B founders, kingmakes a competitor's single-vendor `v0.1` MIT spec (no express patent grant; Warp owns the roadmap and mark), and conflicts with Soleur's BSL 1.1 / CLA **business & IP strategy** (open-sourcing core orchestration hands hosted competitors Soleur's commercial moat). Launch-day community prototypes (`vosbek/glass-factory`, `azweb76/ai-forge`, 0★) also contest any "first OSS runtime" marketing claim, though they are too early to prove market closure.
3. **Competitive risk profile & durable moat:**
   - **Direct competition for current Segment B ICP:** Low
   - **Architectural overlap:** Moderate (authoring layer)
   - **Future product convergence:** High
   - **Engineering infrastructure commoditization:** High
   - **Potential interoperability value:** Moderate
   - **Soleur's durable differentiation:** Warp provides infrastructure for teams to *build* a software factory; Soleur's value proposition is **operating the AI Engineering Department on behalf of the founder** — persistent AI CTO ownership, accumulated project-specific canonical knowledge, operational responsibility, trust, and verified engineering outcomes.
4. **One mechanic worth cherry-picking post-pilot:** OFS's `scorers/<slug>/scorer.md` (LLM-as-a-judge rubrics with `labels`, `passingScore`, `samplingRate`) and `benchmarks/<suite-slug>/` (SHA-pinned replay benchmarks across model/harness matrices) — revisit OFS import/export only when real ecosystem adoption, spec stability, and customer interoperability demand warrant it.

Targeted single-entry addition; `last_reviewed` on the index left at `2026-07-04`.

## Matrix detail (overlap-matrix Differentiation cell)

**Open infrastructure for software factories (`warp.dev/factories`) + MIT Open Factory Spec `v0.1` (`warpdotdev/open-factory-spec`, 596★ / 35 forks on 2026-12-11).** Declarative `factory.yaml` blueprints (stages, semantic `when` transitions, human `gates`), `foreman` + specialist workers, `SKILL.md` skills, automations/webhooks, Linux/macOS/Windows cloud runners, LLM-as-a-judge `scorers/`, and SHA-pinned `benchmarks/`. Cloud platform ("Oz" cloud agents) runs Claude Code, Codex, and Warp Agent in beta; Enterprise adds BYOLLM (Bedrock/Vertex), self-hosted Docker/K8s runners, secret redaction, auditability, cross-harness agent memory (Research Preview), and white-glove implementation for 10+ engineer orgs. Pricing (`warp.dev/pricing`, verified 2026-12-11): **Free $0/mo** (BYO API keys for individuals/orgs `<=10` employees, limited cloud agents); **Build $20/mo** (`$18/mo` annual, `$20` API-rate usage + team spend cap); **Max $200/mo** (`$200` usage); **Business $50/user/mo** (up to 25 seats, SAML SSO, admin controls, BYO keys `>10` employees); **Enterprise Custom** (BYOLLM, self-hosted runners, autonomy controls, analytics API). Warp claims ZDR with contracted model providers.

*(The live Convergence-risk read stays in the index matrix row.)*
