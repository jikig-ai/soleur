---
title: "ADR-349 — OpenCode as a vendor-neutral sandbox engine: subprocess adapter, route-config eligibility chokepoint, proxy-first credentials, synthetic-only qualification"
status: adopting
date: 2026-12-14
plan: knowledge-base/project/plans/archive/20261214-182458-2026-12-14-feat-opencode-cloud-sandbox-plan.md
spec: knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/spec.md
issue: 14165
supersedes: none
related: [ADR-030-multi-tenant-deploy-substrate, ADR-272, ADR-278-opt-in-open-web-egress-via-dedicated-connect-gateway]
---

# ADR-349 — OpenCode as a vendor-neutral sandbox engine

> **Ordinal note:** 349 is the next free ordinal at authoring time (provisional). The ship-time ordinal gate re-verifies against `origin/main`; any renumber sweeps the plan and spec for the old ordinal in the same edit.
>
> **Status `adopting`:** this ADR describes the target state. Gates are pending — qualification is synthetic-only, every route is configuration-off, and the `opencode-engine` flag is OFF. Status flips per route as the plan's Phase 5 criteria are recorded; it is not deferred to a follow-up issue.

## Context

Soleur's Segment B pivot runs a cloud AI coding harness inside per-tenant sandboxes. Claude-only is a single-vendor blast radius. The operator selected OpenCode (MIT, self-hostable) as the first vendor-neutral harness adapter, under two hard constraints: no dependence on OpenCode subscriptions (Zen/Go-class hosted billing is out), and free model choice per tenant/run via per-tenant API keys (BYOK or per-tenant Soleur-owned Model-1 keys) — never a hard-coded vendor model. The eligibility spec (`feat-cloud-harness-sandbox-eligibility`) deliberately built no adapter; its Non-Goal is superseded for OpenCode only by the 2026-12-14 spec amendment.

## Decision

1. **Subprocess adapter, `opencode run --standalone --format json`.** A third `EngineAdapter` (`opencode-code-adapter.ts`, mirroring the Codex precedent file-for-file) fronting the pinned binary as a per-turn subprocess via `opencode-launcher.ts`. `--standalone` is hard-coded in the single argv builder (never the shared managed service — the collision was reproduced); `--auto` is never passed and approvals return typed `unsupported`. ACP and resident `serve` are deferred (DC-4).
2. **Route config is the eligibility chokepoint.** `opencode-route-config.ts` is the only path from a dispatch to a provider/model. Default-deny: no CONFIRMED register cell, no route; billing model is part of route identity (BYOK never falls back to a Soleur key); EU residency is enforced pre-spawn; the founder-cap pre-check gates Model 1. Subscription-billed provider ids (`opencode`, `opencode-go`, from the clean-HOME probe) are denied by construction — DC-6 allowlist-by-route, probe-pinned by enumeration tests.
3. **Proxy-first credential injection (target shape; proxy PLANNED, not built).** Per-tenant keys (BYOK lease or Model-1 per-tenant Soleur key under the ADR-030-multi-tenant-deploy-substrate addendum) are leased per run and mode-locked; the target delivery stamps real keys server-side at a loopback credential-injecting proxy that does not exist yet (#14182) — until it lands, env-shape delivery fails closed at the resolver (empty gauntlet-approved set) and proxy-shape carries only a non-secret placeholder in the OpenCode process env, with the tenant config file referencing the env slot by name. Process-env delivery remains the measured fallback per provider, enabled only where the gauntlet proves it (DC-5). No key is ever materialized in a tenant-readable file.
4. **Synthetic-only qualification until measured.** The binding factory refuses `customer` data class; per-tenant HOME + all four XDG roots and `--standalone` are structural, but whether OpenCode-spawned tools run under the bwrap sandbox is unmeasured, and #9773 Stage 1 has not landed. Customer-data enablement per route requires: CONFIRMED cell + gauntlet pass for that credential shape + ADR-030-multi-tenant-deploy-substrate addendum in force (Model 1) + #9773 boundary or CTO-recorded equivalent + founder cap configured. A route-decision audit event (route, provider, model, billing, register state, credential source, data class) is emitted pre-spawn.
5. **Pinned binary.** The runner image installs `opencode-linux-x64.tar.gz` v2.5.1 from the GitHub release by SHA256 in Dockerfile Stage 3, mirroring the Claude pin discipline (pin-agreement test). The binary is resolved only from the pinned image path — no env override and no PATH/`/usr/bin` fallback (#14182); absence fails typed.

## Consequences

- Positive: harness choice leaves the legal surface (MIT, self-hosted); any model is selectable per tenant/run through OpenCode's own `provider/model#variant` mechanism; eligibility is a config edit per register flip, not a code change.
- Negative/accepted: OpenCode's own tool sandboxing is unmeasured — until the real-sandbox gauntlet arm passes, the engine carries no real tenant credential and no customer data; approvals are unsupported in v1; the binary adds ~134 MB to the image layer cache.
- The ADR-291 operator-side `opencode` harness element (dev-machine plugin) is a different surface; C4 names the new element `opencodeEngine` so the two are never conflated.

## Recorded divergences from the Codex precedent (plan Deepen-Pass, 2026-12-14)

The adapter mirrors the Codex precedent file-for-file with exactly two recorded divergences:

1. **Binary pin follows the Claude pattern, not Codex.** The Dockerfile carries no Codex binary (Stage 3 = Claude Code + LikeC4 only), so Phase 1's opencode pin follows the Claude pin discipline rather than a supposed Codex precedent.
2. **Lease builder wired in production.** Codex's launcher has no production `environment(lease)` caller today; the OpenCode launcher wires its lease builder in Phase 1 and governs it with the Guard 2 census, closing that gap by design rather than inheriting it.

## References

- Plan: `knowledge-base/project/plans/archive/20261214-182458-2026-12-14-feat-opencode-cloud-sandbox-plan.md`
- Probe & gauntlet evidence: `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/exploration/opencode-adapter-design.md`
- Register: `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/register.md`
- ADR-030-multi-tenant-deploy-substrate addendum (2026-12-14, same PR lifecycle) — slug-disambiguated 2026-12-14 (#14181): there are two ADR-030s (…-inngest-as-durable-trigger-layer is unrelated); ADR-272 (credential deny measurement); ADR-278 (egress forwarder reuse point).
