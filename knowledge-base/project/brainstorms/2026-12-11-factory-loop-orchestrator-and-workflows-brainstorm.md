---
date: 2026-12-11
topic: factory-loop-orchestrator-and-workflows
lane: cross-domain
---

# Factory Loop Orchestrator, Internal Workflows, Warp OFS Evaluation & Substrate Research

## What We're Building

An architectural direction and ADR-seed (`ADR-344`, `status: proposed`) defining Soleur's **Factory Layer / Outer Loop Orchestrator**, **internal declarative Workflows** (`Brainstorm`, `Plan`, `Implement`, `Review(RO)`, `Compound`, `Ship`, plus `Main Guard` automated Andon Cord), and **Post-Pilot Stage Evals**, paired with a verified evaluation of:

1. **Warp's Open Factory Spec (`warpdotdev/open-factory-spec`, v0.1, MIT)** vs. Soleur's three Excalidraw architecture diagrams (`Software Agentic Factory MVP Architecture`, `software-factory`, `Soleur C1 Arch`) and shipped runtime — parked (Option A) and logged in [tier-3-warp-factories.md](../../product/competitive-intelligence/tier-3-warp-factories.md).
2. **Uber Engineering's PortCon Factory Deck** (*The Infinite Improbability of Factory Engineering at Uber*, Nov 2026, `eng.uber.com/slides/portcon/deck.html`) — distilled into a Day-1 vs. Post-Pilot vs. Skip triage matrix tailored to Segment B (`<=5`-person SaaS founders, Epic `#13980`).
3. **Customer-critical Orchestrator Substrate Research** — evaluating Soleur's current self-hosted **Inngest v4** singleton host against **Cloudflare Workflows + Durable Objects**, **Restate**, **DBOS**, and **Temporal** on security, multi-tenancy, HA/failover, GDPR/sub-processor posture, licensing, and cost.

### Reference Excalidraw Architecture & Sequence Diagrams (Created 2026-12-11)

- **Technical Architecture:** [Soleur Factory Technical Architecture (`OrchestratorFactory` + `RuntimeFactory`)](https://app.excalidraw.com/s/GsZKtODg2s/7wc0J72drpj)
- **Feature / Bug Fix Full Loop Sequence:** [Sequence — Feature & Bug Fix Full Loop](https://app.excalidraw.com/s/GsZKtODg2s/9d5K4eRgUbh)
- **Parallel Agent Concurrency & Red-Main Andon Cord Sequence:** [Sequence — Parallel Agents & Red-Main Andon Cord](https://app.excalidraw.com/s/GsZKtODg2s/1qryOP1EPiJ)

## Why This Approach

Today Soleur relies on **49 non-test hook scripts** in `.claude/hooks/`, a **101 KB** `commands/go.md`, a **144 KB** `skills/brainstorm/SKILL.md`, and ~42 KB of `AGENTS.rules.md` to prevent a long-lived LLM session from skipping steps or losing workflow state after context compaction. Extracting deterministic outer-loop control into a dedicated **Loop Orchestrator** driving narrow, composable **internal Workflows** directly addresses token/retry waste, compaction amnesia, and hook sprawl while preserving Epic `#13980`'s soft freeze ahead of the Jan–Feb 2027 funding gate:

- **Option A (Selected — Park Warp OFS runtime; design internal Loop Orchestrator behind `OrchestratorFactory` & `RuntimeFactory`; build on Pilot #1–3 telemetry):** Zero distraction from `#13980` Waves 1–3 and Paid Partner #2+ trust/legal P0s; piggybacks stage-level spend/retry attribution onto Wave 3's credit/cap ledger so Pilots #1–3 identify the real bleeding stages empirically.
- **Rejected — Build an open-source Warp OFS v0.1 runtime:** Unanimously rejected by CTO, CPO, CMO, and CLO. Targets Warp's 10+ engineer platform-team buyer (contradicting today's Segment B pivot), violates `#13980`'s soft freeze, kingmakes a single-vendor `v0.1` MIT spec (no express patent grant), collides with Soleur's BSL 1.1 / CLA boundaries, and already has two Day-1 community prototypes (`vosbek/glass-factory`, `azweb76/ai-forge`).
- **Rejected — Customizable multi-department workflow studio / marketplace now:** Hard-parked to Phase 2+ (`Post-MVP / Later`) until `>=10` retained Segment B partners, `>60%` gross margin, and validated 2nd-department pull.

## Key Decisions

- **Terminology:** Name declarative stage definitions **Workflows** (never "recipes"). Keep them **internal-only** for Partners 1–5 (zero customization UI, preserving Amélie's 6-destination V1 UX).
- **Separate Persistent AI CTO from `OrchestratorFactory` (5-layer authority stack):** *Resetting execution context between stages is desirable; resetting engineering context is not.* The **Persistent AI CTO** owns **engineering strategy, prioritization, technical decisions, customer relationship, and canonical project knowledge & memory** (architecture, history, roadmap, constraints, operational knowledge) across the product's lifetime, independently of sessions, models, harnesses, or orchestrator backends. `OrchestratorFactory`, `AgentHarnessFactory`, and `RuntimeFactory` are pure abstraction boundaries — not independent sources of engineering authority — and the Factory Loop Orchestrator MUST be replaceable without altering AI CTO identity, knowledge, or objectives. Every stage dispatch MUST receive a **scoped, versioned `projectContextRef`** in addition to the task-specific `artifactManifest`.
- **Loops, not linear phases (Uber Slide 15):** Keep fast inner checks (`lint`, `typecheck`, `unit-test`, `<=3` tries) **warm inside one `Implement` session** to preserve prompt-cache reuse (Uber Slide 13: `-50%` session cost on the same model). Reset context strictly at **outer loop boundaries** (`Plan | Implement | Review(RO) | Compound`) using a shared static prefix and compact `artifactManifest` handoff.
- **Unified runner + dedicated Read-Only Review harness (Uber Slides 4 & 19):** Run one unified RW agent runner parameterized by stage Workflow (no separate agent islands), paired with a stripped-down `mode: "ro"` Review harness (no shell, no writes, fixed turn/time cap, changed-lines severity verdict routing `PASS(headSha) -> Compound`, `CODE_FIX -> Implement`, `DESIGN_FLAW -> Plan`).
- **Deterministic CI Gate before any LLM fixer (Uber Slide 17):** Classify `infra | flake | rate_limit` deterministically (`$0` LLM, backoff/escalate); only `compile | test | lint | conflict` routes `ci_gate -> Implement` within bounded retries (`ciRetries < 2`).
- **Bounded circuit breakers + Knowledge-only escape hatch:** Cap backward loops (`implRetries <= 2`, `replanCount <= 1`, `ciRetries <= 2`) plus run-level `maxCents` and TTL. Tripping any breaker exits to `ESCALATED` (`action-required` + Knowledge-only diff, never broken code).
- **Loop 5 (`Main Guard` Automated Andon Cord — revised from Uber Slide 21):** Concurrency is driven by **parallel agent sessions**, not human headcount (`jikig-ai/soleur` already hits parallel red-main collisions like `#5951`/`#12610`/`#12733` and merge-queue stalls `#14008`/`#13994`/`#13988`/`#13963`). Serialize `ship:${repoId}` (`limit: 1` for Partners 1–5; Merge Queue `ALLGREEN` on multi-PR repos) behind a `mainHealth === "green"` gate; on red `main`, automatically pause queued ships and dispatch **1 priority `main_repair` run** reusing the exact same CI Classifier + Fixer Workflow (hotfix or auto-revert + `enqueue(jump: true)`), then resume queued PRs once green. Explicitly **skip** custom distributed `submitqueue`, peak traffic-shaping, Devpod fleets, Emulator Grids, Context Graphs, and Skills Marketplaces.
- **Product boundary (CPO):** Risk-Gated Landing maps 1:1 to Amélie's **4 founder approval cards** in the authenticated web app (`ADR-309`); Success + Guardrail metrics map to `Home`/`Product` (shipped features + spend vs. cap paired with uptime/incidents) and internal ops (cost-to-serve `<40%` paired with retry waste & escalation hours); all loops/CI/review/Andon machinery remain invisible to founders.
- **Swappable-Provider Factory Principle (`OrchestratorFactory` & `RuntimeFactory`):** Whenever Soleur uses an infrastructure/execution concept with swappable providers, wrap it behind a typed Factory interface from Day 1 — mirroring existing `agent-engine-adapter-factory.ts` (`AgentHarnessFactory`). Build **`OrchestratorFactory`** now even on top of Inngest (`dispatchStage`, `waitForEvent`, `acquireRepoShipLock`, `setMainHealth`) so swapping to **Cloudflare Workflows + Durable Objects** (or Restate) minimizes customer risk, and apply the identical pattern to **`RuntimeFactory`** (`bwrap/VM`, **Cloudflare Sandbox**, **Kubernetes Agentic Cluster**, Daytona, E2B).

## Orchestrator Substrate Security, HA, Failover & Licensing Research (2026-12-11)

Because **all customers** will rely on the Loop Orchestrator, we audited Soleur's live Inngest deployment (`apps/web-platform/infra/cloud-init-inngest.yml`, `ADR-100`) and four alternative durable-execution engines.

### Critical Findings on Current Self-Hosted Inngest v4

1. **Single Point of Failure (SPOF) on HA / Failover:** Soleur currently runs a **dedicated singleton host** (`soleur-inngest`) with **host-local Redis AOF** on a LUKS-encrypted volume (`/mnt/data`, `#7695`) plus external Postgres. A node/DC outage freezes all workflows until replacement. Self-hosted OSS Inngest has **no built-in active-active cluster consensus** — true HA requires external HA Redis (Sentinel/Cluster with strict quorum to avoid split-brain on locks/throttles) + HA Postgres + external LB + zero official self-hosted SLA.
2. **Strong Host Security, Logical Multi-Tenancy Only:** Existing host hardening is solid (`nftables` scoping `:8288/:8289` to web-host private IPs only, `stunnel4` TLS `#10136`, LUKS-at-rest `#7695`, `/api/inngest` HMAC signing). However, OSS Inngest shares one global Redis/Postgres store across tenants and does not encrypt step payloads per tenant unless custom SDK encryption middleware is added. **Hard rule:** never place customer secrets, raw PII, or source code blobs in orchestrator event/step payloads — pass compact `artifactManifest` pointers + `headSha` only.
3. **SSPL 1.0 Licensing Risk (`inngest/inngest` LICENSE verified 2026-12-11):** The Inngest server is licensed under **Server Side Public License v1.0 (SSPL 1.0)**. Using it strictly as an internal backend scheduler is lower-risk today, but SSPL Section 13 carries well-known SaaS boundary ambiguity and becomes an acute legal risk if Phase 2+ ever exposes customizable workflow-as-a-service surfaces. Requires CLO / IP counsel sign-off before committing to Inngest as the long-term multi-tenant customer orchestrator.

### 5-Engine Comparison Matrix

| Engine | License (Verified) | HA & Failover | Security & GDPR / Sub-Processor | Ops & Cost (4-Person Team) | Fit for Soleur Loop Orchestrator |
|---|---|---|---|---|---|
| **Self-Hosted Inngest v4** *(current)* | **SSPL 1.0** *(risk flag)* | **Singleton SPOF today**; no native OSS consensus; HA needs external Redis Sentinel/Cluster + HA Postgres + LB; no SLA | Host hardened (`nftables`/`stunnel4`/`LUKS`/`HMAC`); logical multi-tenancy only; no new sub-processor | Already deployed; high ops to reach true HA | **Acceptable for Partners 1–5** (Mon–Fri CET business-hours SLA) behind `OrchestratorFactory`. **Do NOT lock in** for 24/7 HA scale. |
| **Cloudflare Workflows + Durable Objects** *(front-runner for scale)* | Managed SaaS (no SSPL/copyleft) | **Managed HA & automatic failover** via Durable Objects SQLite; eliminates singleton VM + Redis SPOF completely | **Zero new sub-processor** — Cloudflare Inc already in `article-30-register.md` (DPF + SCCs + CBPR). Supports `jurisdiction: "eu"` pinning execution + state inside EU *(still US corporate importer under Ch. V)*. Native per-tenant / per-repo DO isolation (`MainGuardDO`) | **Lowest ops & cost:** `$5/mo` Workers Paid + tiny step/CPU fees; `waitForEvent`/`sleep` bill **$0 CPU** and don't count against concurrency limits | **Strongest Post-Pilot target:** TypeScript-native outer state machine dispatches `RuntimeFactory` sandboxes over HTTP/Tunnel (`ADR-331`); `MainGuardDO` gives split-brain-free per-repo ship lock + Andon Cord. Mitigate vendor lock-in via `OrchestratorFactory`. |
| **Restate** (`restatedev/restate`) | **BSL 1.1** with explicit SaaS + GUI/DSL carve-out (EU entity `Restate GmbH`) | **Built-in Raft consensus HA** in a single Rust binary (no Redis SPOF); Virtual Objects map 1:1 to `MainGuard` + per-run state | Self-hosted on Hetzner EU (`hel1`/`fsn1`/`nbg1`) — zero new third-country transfer | Low-Medium ops (manage 3-node Hetzner Raft cluster) | **Best self-hosted escape hatch** if strict non-Cloudflare portability or zero US-importer orchestration is required. |
| **DBOS** (`dbos-transact-ts`) | **MIT** | Inherits Postgres HA directly; zero extra daemon | Self-hosted / Supabase EU; zero new sub-processor | Lowest extra infra, **but** needs a **dedicated** Postgres instance to avoid `Ref #5736` WAL saturation on primary app DB | Viable lightweight fallback, weaker per-repo virtual-object lock ergonomics than Cloudflare DO / Restate. |
| **Temporal** (`temporalio/temporal`) | **MIT** | Gold-standard distributed HA + per-tenant Namespaces | Self-hosted EU or Temporal Cloud (adds US sub-processor + per-action cost) | **Highest ops** (Frontend/History/Matching/Worker + DB + visibility); strict replay determinism + `Continue-As-New` boilerplate | Overkill for 4-person team pre-Series A; revisit only at enterprise scale (`100+` concurrent tenant factories). |

### Substrate Sequencing Verdict

1. **Partners 1–5 (now → Jan–Feb 2027 funding gate):** Build the thin **`OrchestratorFactory`** interface wrapping existing self-hosted Inngest v4 (zero customer-facing churn during `#13980` soft freeze, minimal risk when switching backends later), require **zero secrets/PII/code in payloads**, verify `/mnt/data` backup/RTO runbook, and piggyback **stage-level cost/retry attribution** onto Wave 3's credit/cap ledger.
2. **Post-Pilot #1–3 (before Partner #6+ or 24/7 SLA):** Run a **1–2 day comparative spike** implementing `OrchestratorFactory` on **Cloudflare Workflows + Durable Objects (`jurisdiction: "eu"`)** (primary candidate) vs. **3-node Hetzner Restate** (self-hosted fallback), plus CLO verification of Inngest SSPL 1.0 vs. Cloudflare EU-jurisdiction Art. 30 update (`PA-*` entry + Cloudflare-to-origin mTLS/Tunnel verification per `ADR-331`).

## User-Brand Impact

- **Artifact:** Soleur Factory Loop Orchestrator (`OrchestratorFactory` & `RuntimeFactory`), internal multi-stage Workflows (`Brainstorm | Plan | Implement | Review(RO) | Compound | Ship` + `Main Guard` Andon Cord), and Warp Factories competitive-intelligence record.
- **Vector:** An orchestrator SPOF outage, split-brain ship-lock race merging broken code to customer `main`, unredacted customer secrets/PII leaking into orchestrator step logs/payloads, or an SSPL 1.0 licensing challenge on customer-facing workflow execution could cause a customer production incident, GDPR Art. 33 breach, or commercial/IP exposure.
- **Threshold:** `single-user incident`.

## Domain Assessments

**Assessed:** Engineering (CTO), Product (CPO), Marketing (CMO), Legal (CLO)

### Engineering (CTO)

**Summary:** Verified Epic `#13980` `OPEN`, `factory-map.md`, `workflow-fidelity.ts` (`DECLARED_TRANSITIONS`), `agent-on-spawn-requested.ts` (`PER_SPAWN_COST_CEILING_CENTS = 260`), `cloud-init-inngest.yml`, and `eval-harness/`. Confirmed OFS `v0.1` overlaps only ~25–30% (authoring syntax) and solves zero Wave 3 trust/isolation blockers. Ruled: build internal Loop Orchestrator with warm inner loops (`Implement` `<=3` pre-push tries), context resets strictly at outer loop boundaries (`Plan | Implement | Review(RO) | Compound`) to preserve prompt-cache reuse, deterministic CI failure classification (`infra = $0`), SHA-pinned review/approval verdicts, bounded backward loops with `ESCALATED(knowledge-only)` exit, and Loop 5 `Main Guard` automated Andon Cord. Reject Mastra and Temporal for Day 1; wrap durability behind `OrchestratorFactory` (and compute sandboxes behind `RuntimeFactory`) and spike **Cloudflare Workflows + Durable Objects (`jurisdiction: "eu"`)** vs. **Restate** before scaling past singleton Inngest.

### Product (CPO)

**Summary:** Confirmed hard NO on building an OSS OFS runtime (opposite 10+ engineer buyer, violates `#13980` soft freeze ahead of Jan–Feb 2027 funding gate). Keeping internal Workflows (`(a)+(b-i)+(c)`) as a Segment B COGS/reliability lever while hard-parking customizable/marketplace workflows (`(b-ii)`) to Phase 2+ (`>=10` partners, `>60%` gross margin) protects Amélie's 6-destination V1 UX. Risk-Gated Landing maps 1:1 to the 4 founder approval cards; loops stay strictly under the hood. Piggyback stage-level spend/retry attribution onto Wave 3's credit ledger so Pilots #1–3 unlock orchestrator build empirically (`COGS >= 40%` after 30d, compaction/retry `>= 15%`, single stage `>= 30%` burn, or unattended pass rate `< 80%`).

### Marketing (CMO)

**Summary:** Hard NO on building an OSS OFS runtime — audience mismatch (DevTools platform engineers vs. Segment B founders + referring angels/VCs), Day-1 first-mover claim already dead (two 0★ community repos launched 2026-12-11), kingmakes Warp's standard, and causes brand whiplash immediately after demoting BSL/CLI and hero factory wording in `#13980`. Logged Warp Factories in Tier 3 competitive intelligence; revisit OFS only if it survives past launch hype.

### Legal (CLO)

**Summary:** Hard NO on OSS OFS runtime while `#13980` Legal Gate A remains open: extracting orchestration into MIT/Apache-2.0 undermines Soleur's BSL 1.1 moat and creates a CLA trap (`jikig-ai/soleur` CLA); OFS is MIT-licensed (no express patent grant) and lacks GDPR Art. 28/32 controls across `repos`/`secrets`/`mcpServers`/`scorers`. Added substrate license & transfer findings: `inngest/inngest` is **SSPL 1.0** (requires IP counsel sign-off before multi-tenant customer workflow expansion), whereas Cloudflare Workflows uses an existing `article-30-register.md` processor (`Cloudflare Inc`, DPF + SCCs + CBPR, EU-jurisdiction storage/execution; requires Art. 30 activity update + `soleur:gdpr-gate` prior to production) and `Restate` carries BSL 1.1 with an explicit SaaS/DSL carve-out.

## Open Questions

- **Cloudflare Workflows + Durable Objects spike (Post-Pilot #1–3):** Verify exact per-step timeout, subrequest cap, mTLS/Cloudflare Tunnel (`ADR-331`) auth to Hetzner sandbox runners, and `jurisdiction: "eu"` wrangler/Terraform IaC parity vs. 3-node Hetzner Restate before moving customer workflows off singleton Inngest.
- **Wave 3 credit ledger stage-attribution schema:** Confirm with `#13980` Wave 3 plan that the real-time credit/cap ledger tags `workflow_stage` and `retry_reason` per agent call so Pilots #1–3 produce the exact unlock metrics.
- **CLO / outside IP counsel check on Inngest SSPL 1.0:** Confirm safe boundary for current internal cron/dispatch usage vs. customer-critical Loop Orchestrator prior to Partner #6+.

## Roadmap Drift

```text
none
```

`roadmap.md` was not edited by this brainstorm.

## Next Steps

- Respect Epic `#13980`'s soft freeze: ship Waves 1–3 and close 3–5 paid Segment B pilots first, ensuring Wave 3's credit/cap ledger logs per-stage token spend and retry counts.
- Once Pilot #1–3 telemetry trips an unlock trigger (or before Partner #6+ / 24x7 SLA), run the 1–2 day `OrchestratorFactory` spike (**Cloudflare Workflows + Durable Objects EU** vs. **Restate Hetzner EU**), promote `ADR-344` from `proposed` to `accepted`, and proceed to `soleur:plan`.
