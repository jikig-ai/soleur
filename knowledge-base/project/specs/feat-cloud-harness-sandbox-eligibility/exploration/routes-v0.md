# Proto-D Route Table v0 — register-driven, fail-closed

**Date:** 2026-12-14 · Design sketch for the plan stage; no code. Companion: `approach-d-routing.md`, `vendor-confirmations/register.md`.

## Semantics (the whole design in five rules)

1. **Default deny.** A route exists in config but is disabled unless its register cell(s) read CONFIRMED. UNKNOWN/UNVERIFIED/SENT/EXCLUDED all mean off.
2. **Register is the source of truth.** Route enablement mirrors `register.md` outcomes; flipping a cell at the 28 Dec gate flips exactly its routes, by config edit in that PR — no code deploy, no prompt change.
3. **Residency before cost.** EU tenant payloads may only dispatch to routes with `eu_tenant_data: true`. This filter runs before task-class and cost routing, in code.
4. **Billing is part of the route identity.** Soleur-API and BYOK are separate routes against the same provider, enabled by different cells. A BYOK route never falls back to the Soleur key, and vice versa.
5. **Failover only within enabled routes.** Proto-D order below skips disabled routes; if no enabled route fits the task class + residency, the job fails closed with a typed reason (not a silent downgrade to an ineligible provider).

## Table v0

| Route id | Harness | Provider / billing | Enabled by (register cells) | EU tenant data | Task classes | Failover |
|---|---|---|---|---|---|---|
| `claude-api-primary` | Claude Agent SDK (native binary) | Anthropic API / Soleur account | #1 CONFIRMED | Yes (30-day retention until ZDR signed — route caveat, see inventory) | judgment, mechanical | → `openai-api-failover` |
| `claude-api-byok` | Claude Agent SDK | Anthropic API / tenant key | #2 CONFIRMED | Yes (tenant's own DPA posture) | judgment, mechanical | none (BYOK never falls back to Soleur key) |
| `openai-api-failover` | Codex app-server (existing adapter, flag-off today) | OpenAI API / Soleur account | #4 CONFIRMED | Yes (DPA exists; tenant config per inventory checklist) | mechanical first; judgment only after gauntlet + evals | → `gemini-vertex-backstop` |
| `openai-api-byok` | Codex app-server | OpenAI API / tenant key | #3 CONFIRMED | Yes | mechanical | none |
| `gemini-vertex-backstop` | OpenCode (MIT, self-hosted) | Gemini API/Vertex paid / Soleur GCP | documented surface (no register cell; re-verify trigger on terms change) | Yes (paid tier) | mechanical | terminal |
| `grok-api` | Grok Build headless (`grok -p`) | xAI API / Soleur account | #5 CONFIRMED | Only via ZDR API if confirmed in reply | mechanical | → `gemini-vertex-backstop` |
| `grok-api-byok` | Grok Build headless | xAI API / tenant key | #6 CONFIRMED | As above | mechanical | none |
| `deepseek-api` | DeepSeek Harness (MIT) | DeepSeek API / Soleur account | **disabled — EXCLUDED cell #7** | **No** | — | — |
| `deepseek-harness-custom` | DeepSeek Harness (MIT) | tenant-configured provider (inherits that provider's route verdict) | n/a (harness-neutral) | per configured provider | per provider | — |
| `devin` | — | Cognition | **disabled — prohibited absent written approval** | — | — | — |

## Routing algorithm (proto-D, deliberately boring)

```
candidates = routes(enabled AND eu_ok(tenant) AND task_class ∈ route.task_classes)
if empty: fail(ROUTE_UNAVAILABLE)            # typed, surfaced, no silent fallback
pick: task_class == judgment → first by failover order
      task_class == mechanical → cheapest enabled candidate under per-job cost ceiling
dispatch with: per-tenant key (Model 1) or tenant key (BYOK), pre-call cap check,
               ADR-272-class credential deny for that harness (gauntlet-gated)
on throttle/ban/timeout: failover to next candidate iff route.failover_to set
                         and job state is resumable; else fail typed
```

## Plan-stage hardening (explicitly deferred from v0)

- Parity guard between `register.md` outcomes and this table once it becomes config (parse or generate; a hand-mirrored table will drift — the register-CI pattern applies).
- Per-route eval bars gating enablement (Approach D exploration, failure mode 2).
- Per-route credential gauntlets (only Claude measured today; Codex design in `prerequisites.md`).
- Route-decision audit logging: every dispatch records route id, billing model, register cell state at dispatch time.

## Baseline exception (pilot honesty)

Today's operator/pilot Claude usage runs under existing postures (PA-22 operator BYOK; PA-34 alpha-tester sub-processor chain with its recorded gaps). V0 governs *customer sandbox routes for Segment B*; it does not retroactively bless or block the pilot surfaces, which stay governed by their existing records until the customer DPA (Wave 3) replaces them.
