# Cloud AI Harness Sandbox Eligibility for the Multitenant SaaS

**Date:** 2026-12-14 · **Lane:** cross-domain · **Tracking:** Epic #13980 (Segment B ICP & MVP realignment — "Your AI Engineering Department led by a persistent AI CTO") · **Draft PR:** #14165

Draft material requiring professional legal review; not legal advice. Vendor terms verified live against official sources on 2026-12-14; clause quotes are short excerpts with URLs.

## User-Brand Impact

- **Artifact:** the cloud AI coding harness executing inside a per-tenant sandbox for Soleur SaaS customers, reached through the Soleur webapp.
- **Vector:** a vendor bans/throttles a pooled account mid-work, a customer's own credential is flagged because Soleur automated it, or customer code is trained on / retained contrary to Soleur's DPA promise — any one founder harmed is the incident.
- **Threshold:** single-user incident.

Tagged as **user-brand-critical** (auto, per #5175). CPO + CLO + CTO were spawned in parallel at Phase 0.5, plus an independent live-terms researcher. The plan derived from this brainstorm inherits `Brand-survival threshold: single-user incident` unless overridden.

## What We're Building

A verified eligibility matrix answering: which cloud AI harnesses (Claude, Codex, Grok, Devin, Antigravity, OpenCode, DeepSeek Harness) may Soleur lawfully and technically run inside a per-tenant sandbox for SaaS multitenant customers, under two billing models the operator scoped:

- **Model 1 — Soleur-paid API:** Soleur is the vendor's commercial API customer (per-token to Soleur); customers interact only via Soleur's product.
- **Model 2 — Customer BYOK:** each tenant supplies its own vendor API key (or, where a vendor expressly sanctions it, its own subscription sign-in), injected per-sandbox and billed to that tenant.

Pooled consumer subscriptions (one Soleur subscription shared across tenants) were excluded by the operator and are independently prohibited by every vendor checked — see the matrix footnote.

## The Verified Matrix (reconciled across CLO, CTO, researcher; decisive Claude clause re-fetched by the parent)

| Harness | Model 1: Soleur-paid API powering Soleur SaaS | Model 2: Customer BYOK in Soleur sandbox |
|---|---|---|
| **Claude** (Code / Agent SDK) | **Permitted-with-guardrails via API/Agent SDK only.** Anthropic Commercial §A.1 permits use "to power products and services Customer makes available to its own customers"; developers building products "should use API key authentication through Claude Console" ([legal page](https://code.claude.com/docs/en/legal-and-compliance), re-fetched 2026-12-14). **Not** via the Claude Code binary billed to end users: "Customers may not pay for, resell, or intermediate Claude usage on their end users' behalf." §D.4 competing-product reading for an "AI CTO" product is **unverified** — confirm in writing before scaling. | **API key: permitted-with-guardrails** (billed to key owner, not resold/intermediated). **Subscription: narrow exception only** — end user signs into the *unmodified* binary through Anthropic's own flow; Soleur may not collect/store/intermediate tokens. |
| **Codex** (OpenAI) | **Permitted-with-guardrails** as an integrated Customer Application (Services Agreement §2.2, effective 2026-01-01). Bare resale/lease of account or keys prohibited (§§3.1, 3.3(g)); "model-access intermediary platform" needs prior review (Usage Policies). | **API key: UNVERIFIED** — §3.3(g) bars buying/selling/transferring API keys "with a third party"; no official quote decides a customer key held by a third-party SaaS. **Subscription (Sign-in-with-ChatGPT) in a hosted paid sandbox: prohibited as designed** — tokens must stay local/user-controlled and use must be free to the user; app-server auth "has never been permitted for commercial or hosted services." |
| **Grok** (xAI, terms now "SpaceXSI") | **UNVERIFIED — conflicting texts.** Enterprise §1.1(c) permits distributing a "Bundled Service" to end users; the AUP/FAQ bar leasing and running services that compete with SpaceXSI. Needs written xAI confirmation or an Order Form carve-out. | **API key: UNVERIFIED** (Enterprise rights "non-transferable"; no quote decides third-party key custody). Subscription-token custody: unverified. |
| **Devin** (Cognition) | **Prohibited absent express written approval.** Platform Terms §2.1: "internal business purposes only, solely for use by you and your Authorized Users"; §2.3 bars competing products and making the service available to non-Authorized-Users. BYOK does not cure it. | **Prohibited as designed** (same clauses; Devin has no BYOK model-key concept). Also: Devin cloud runs in Cognition's VM, not in a Soleur sandbox; the local SDK is beta (`0.0.1-beta.N`). |
| **Antigravity** (Google) | **Prohibited for consumer entitlements** (§6(c): no sharing/pooling/reselling entitlements across users). The paid Gemini API / Vertex route is a *different legal surface* (permitted-with-guardrails under Google Cloud terms) — it is Gemini models, not the Antigravity harness. | **Permitted-with-guardrails:** tenant's own entitlement, *unmodified* harness via supported interfaces/headless mode (§6 "However…" clause). Consumer-tier caveat: "Interactions" are used to improve Google models and may be human-reviewed (§5) — must be disclosed; cannot be promised otherwise in Soleur's DPA. |
| **OpenCode** (sst) | **Permitted (harness).** Self-hosted OSS is MIT ("without restriction… sell copies"). Its *hosted* Zen/Console inference terms bar timesharing/service-bureau use — do not pool hosted OpenCode; self-host the binary. Model access inherits the provider row. | **Permitted (harness)** by design (provider API-key connections); inherits that provider's Model-2 verdict. |
| **DeepSeek Harness** | **Permitted-with-guardrails via DeepSeek API** (Open Platform §1.1: integrate into downstream systems for external end users; keep Soleur's own key server-side/undisclosed). Caveats: harness is public-preview/MIT with promised breaking changes and a "not ready for production" warning; PRC governing law; no EU DPA/ZDR text found (**unverified**). | **Permitted-with-guardrails in custom-model mode** ("obtain and configure the model API yourself", Harness Terms §III). Third-party holding of a customer's *DeepSeek* key is unverified ("do not share… your API key"); a BYOK key for another provider inherits that provider's row. |

**Pooled subscriptions (excluded model): prohibited for all seven** — each vendor's consumer terms contain a verbatim no-share/no-pool/no-provide-account clause. Technically moot anyway: every subscription quota is a per-account pool (Claude 5-hour + weekly, Codex per-seat windows, Antigravity per-Google-Account) that exhausts at small tenant counts with no per-tenant sub-allocation (CTO).

**Correction to prior learning:** the 2026-06-02 learning's "Agent SDK credit effective 2026-06-15" is superseded — Anthropic paused that change (2026-06-15 update) and replaced it 2026-10-07 with monthly API credits for Max/Ultra/Team *when using a linked Console-org API key*; plan-signed-in SDK/`claude -p` use still draws subscription limits (support article 15036540, live 2026-12-14).

## Why This Approach (the verification discipline)

Two cheap probes flipped the naive answer, per `knowledge-base/project/learnings/2026-06-02-brainstorm-framing-split-flips-tos-verdict-and-verify-vendor-terms-live.md`: (1) the **actor/billing split** — pooled-subscription, Soleur-API, and BYOK readings of the same harness have opposite verdicts, so no single "allowed?" answer exists; (2) **live terms over training data** — vendor clauses material to this question changed in Oct–Nov 2026 (Anthropic credit pause, OpenAI SIWC terms effective 2026-11-04, Google Antigravity §6, xAI "SpaceXSI" rebrand). Every decisive verdict above carries a quoted clause; every cell without one is marked UNVERIFIED rather than inferred.

## Approaches Considered (selection explicitly parked by the operator on 2026-12-14)

The operator asked to explore each option — including a multi-harness routing engine — with pros/cons before committing to a recommendation. No approach is selected yet.

### A. Claude-primary API, BYOK as exception (CPO recommendation)
Soleur-paid Claude API/Agent SDK as the single invisible engine behind per-tenant Soleur-owned keys with a founder hard cap checked before every call; other permitted providers only as unmarketed failover; BYOK retained solely as a technical-user exception path.
- **Pros:** continuity with the already-sequenced Anthropic ZDR/Commercial gate (Epic Wave 3 P0); smallest legal surface (one provider's Model-1 reading); matches the Epic's "Soleur-billed execution on per-tenant Soleur-owned keys"; Claude path is the only one already measured for credential-to-Bash denial (ADR-272).
- **Cons:** single-vendor blast radius if Anthropic disputes the §D.4 competing-product reading; no cost arbitrage; BYOK exception still inherits the subscription-sign-in narrowness.

### B. Vendor-neutral harness, multi-provider APIs from day one
Run permitted providers' APIs inside OpenCode (MIT, self-hosted) or DeepSeek Harness (MIT) rather than a vendor's own harness binary.
- **Pros:** harness legality never binds (MIT); provider swap/failover without re-platforming; per-tenant env-key injection is OpenCode's documented pattern; DeepSeek Harness requires an explicit per-launch home (best isolation story in the set).
- **Cons:** largest adapter surface to harden (credential gauntlet unmeasured for OpenCode/DSH); DeepSeek Harness is preview with promised breaking changes; you still inherit each provider's terms for the model call.

### C. Verification-only: chase written approvals before building
Capture this matrix, then obtain written vendor confirmations for the UNVERIFIED cells (xAI Model 1, OpenAI BYOK key-transfer, Anthropic §D.4 reading, Cognition enterprise grant if Devin is wanted) before committing to a sandbox build.
- **Pros:** removes the three brand-critical uncertainties at the single-user threshold; vendor answers are cheap relative to a ban incident.
- **Cons:** serializes the build behind vendor timelines; confirmations may never arrive or arrive scoped too narrowly.

### D. Multi-harness routing engine (operator-proposed)

> Expanded 2026-12-14: `knowledge-base/project/specs/feat-cloud-harness-sandbox-eligibility/exploration/approach-d-routing.md` (routing policy dimensions, per-route eligibility, failure modes, phased A→proto-D→full-D path).
A routing layer selects the harness/model per task (e.g. cheap/fast tier for mechanical work, deep tier for judgment, failover on throttle/ban), along the lines of the existing semantic-tier precedent (ADR-053/ADR-110 tier maps).
- **Pros:** resilience — a vendor ban/throttle degrades one route, not the whole tenant base (the single-user-incident shape CPO rated worst under pooling); task-fit and cost arbitrage across providers (DeepSeek/Gemini API price points vs frontier); routing *inside* the product is invisible to founders if kept unmarketed; de-risks any single UNVERIFIED cell by containing it to one route.
- **Cons:** largest build by far (CTO: week+ substrate; per-harness decoy-credential gauntlets for six unmeasured harnesses; per-tenant egress profiles; pinned adapters for beta/preview harnesses); legal surface multiplies — every route is a distinct (harness × model) verdict cell to keep current as terms drift; quality variance across harnesses needs eval coverage per route; public "multi-harness" positioning is frozen by the Epic's competitive freeze (must stay invisible infrastructure, which limits marketing value); routing *policy* (cost vs quality vs data-residency per task class) is itself an undecided design.
- **Best suited if:** the resilience argument is weighted above build cost, and routing stays an internal tier/failover mechanism rather than a founder-facing choice.

## Key Decisions

| Decision | Rationale |
|---|---|
| Scope = Model 1 (Soleur-paid API) + Model 2 (BYOK); pooled subscriptions excluded | Operator scope 2026-12-14; pooled is prohibited by all vendors regardless |
| Devin excluded from the multitenant offering absent Cognition's express written approval | Platform Terms §2.1/§2.3 (Authorized Users + competing-products bars); researcher and CLO concur |
| Harness is invisible infrastructure — never named in hero/pricing/onboarding | CPO: naming invites "Claude is $20 direct, why Soleur?" and breaks the accountable-department promise; vendor identity only in DPA/sub-processor list |
| API keys only; no pooled or handed-over subscription credentials as the default mechanism | CTO: quota pools + interactive-first auth make subscriptions non-driveable at tenant scale; CLO: credential-sharing clauses |
| Approach selection (A/B/C/D) parked — operator to explore pros/cons before committing | Operator instruction 2026-12-14; reactions to the approach menu above |

## Technical Prerequisites (any approach)

1. **#9773 per-tenant executor / per-tenant HOME** (ADR-075 residual): today agents share mutable `$HOME` CLI state, so no second harness's credential files or transcripts are tenant-isolated yet.
2. **Per-harness decoy-credential gauntlet** replicating ADR-272's measurement (key must not reach sandboxed Bash/tool subprocesses); Claude is measured, the other six are unverified. Codex docs explicitly warn against job-level env keys around repo code — the proxy/broker pattern (Claude `apiKeyHelper`, Grok `auth_provider_command`, Codex Action proxy) is the sanctioned escape.
3. **ADR-030 amendment** before Model 1 at scale: Soleur-held API keys are a credential-aggregation point its hard constraint currently forbids; per-tenant keys + spend caps + a credential-injecting proxy are the compliant shape to record.
4. **Per-tenant egress profiles:** CLI-process vendor endpoints allowed, tenant Bash egress denied (the ADR-272 split, generalized). OpenCode must be forced `--standalone` per tenant (its default shared background server is an isolation failure by design).

## Open Questions

- **Approach selection A/B/C/D** — parked per operator; multi-harness routing (D) to be explored with pros/cons before committing. (open)
- Written confirmations: xAI Model 1 (Bundled Service vs competing-service bar); OpenAI BYOK API-key transfer reading (§3.3(g)); Anthropic §D.4 competing-product reading for an AI-CTO product. Draft pack (register + 3 letters + DeepSeek docs check) prepared 2026-12-14 at `knowledge-base/project/specs/feat-cloud-harness-sandbox-eligibility/vendor-confirmations/` — not sent; operator + counsel approval required first. (open)
- DeepSeek EU posture: **docs check completed 2026-12-14 — DeepSeek API route excluded for EU tenant data.** CN Open Platform Privacy Policy §七.2 reserves training use on de-identified API inputs/outputs absent written agreement; no EU DPA/ZDR/transfer mechanism found. Harness remains usable self-hosted with other providers. Detail: `vendor-confirmations/deepseek-dpa-check.md`. (closed)
- Routing policy, if D is chosen: which task classes route where, on what signals (cost/quality/latency/residency), and who owns the route table's legal currency as terms drift. (open, out of scope until D is selected)

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Legal (CLO)
Model 1 via commercial API is the defensible default (Anthropic §A.1, OpenAI §2.2, paid Gemini/Vertex, DeepSeek Open Platform §1.1); Model 2 as BYOK API-key only, with subscription-OAuth solely where the vendor expressly sanctions per-user sign-in (Claude unmodified binary, Antigravity supported interfaces). Devin excluded absent written approval; xAI Model 1 held as unverified. Enforcement-without-notice clauses make misbuilt shapes a fleet-wide brand risk.

### Engineering (CTO)
Embeddable headless surfaces exist for Claude (already the substrate), Codex, Grok, OpenCode, DeepSeek Harness, and Antigravity-API paths; Devin cloud is a different architecture (vendor VM) and its local SDK is beta. Billing must be API keys — quota pools and ADR-030's no-aggregation constraint force it independent of terms. Prerequisites: #9773, credential gauntlets, ADR-030 amendment, egress profiles. Complexity: medium for hardening Claude alone, large (week+) for the full multi-harness substrate.

### Product (CPO)
BYOK-as-default is a non-starter for the Segment B ICP (Epic already ruled it out); the viable shape is Soleur-billed execution on per-tenant Soleur-owned keys behind a founder hard cap, one invisible engine, no founder-visible harness choice, onboarding never asks the founder to create/fund a vendor account or handle a key. Pooled accounts concentrate blast radius; customer-owned credentials endangered by Soleur's automation are the worst per-user optics at the single-user threshold.

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.

## Next Steps

1. Operator explores approaches A–D (multi-harness routing included) and selects, or commissions the written vendor confirmations in Approach C first.
2. Record the harness/billing architecture decision as an ADR amendment (ADR-030 interaction) once selected — technical fork owned by the CTO lane, not the operator.
3. Proceed to `plan` for the selected approach: prerequisites #9773 + credential gauntlets sequence before any second harness carries tenant credentials.

---

**Corrigendum (appended 2026-12-14, append-only record).** The "not sent; operator + counsel approval required first" note above (Next Steps / open items) is superseded: `vendor-confirmations/register.md` records all three letters as **sent on 2026-12-14**. The original text is preserved unchanged; this note is the correction of record. Cell states remain SENT/UNVERIFIED pending replies (gate 2026-12-28) — sending changed the pack's status, not any cell.
