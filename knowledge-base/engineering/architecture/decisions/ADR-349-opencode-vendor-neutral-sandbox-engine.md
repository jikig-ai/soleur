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

## Addendum — 2026-12-22 (#14404, Stage-1 PR B synthetic OpenRouter groundwork)

Stage-1 PR B adds bounded, strictly flag-off, synthetic-only OpenRouter groundwork without enabling any production route, real/test credential, live OpenRouter/Mistral call (`#14491`/D10), customer UI, or database migration (`207`–`211`):

1. **Pure-leaf rollout hiding (CTO T46):** `Provider` and `PROVIDER_CONFIG` add `openrouter` (`OPENROUTER_API_KEY`, `rolloutHidden: true`, widening `PROVIDER_CONFIG` 15→16 and `SERVICE_PROVIDERS` 13→14 while keeping `EXCLUDED_FROM_SERVICES_UI` untouched at `bedrock`/`vertex` and `server/providers.ts` a pure `VALUE_SAFE_PATH` leaf). `CONNECTED_SERVICES_UI_PROVIDERS` filters out `rolloutHidden` entries so `/dashboard/settings/services` remains at 13 visible cards, and `POST /api/services` refuses rollout-hidden providers with HTTP `403` (`provider_rollout_hidden`) before `validateToken`, encryption, or DB upsert while leaving owner `DELETE` independent for safe local lifecycle cleanup. `api_keys_provider_check` stays at 16 (CTO T44).
2. **Deterministic network-free decoy port (W01):** `server/opencode-broker-decoy.ts` provides a synthetic-only validation port for PR B fixtures with zero network calls and zero `validateToken` fallback; `server/opencode-inference-broker.ts` and sibling-container `soleur-opencode-broker` (`UID/GID 1002:1002`, CTO T43) remain Stage-2 PR C work.
3. **Constrained atomic versioned model-config writer (CTO T2 / W04):** `server/opencode-model-config.ts` writes non-secret `opencode.json` atomically (`temp + fsync + mode 0600 + rename + dir fsync`) with realpath containment inside `roots.tenantRoot`, deterministic canonical SHA-256 digest verification, duplicate-key rejection, hard-locked `allowFallbacks`/`autoRouter`/`discoverySubstitution`/`defaultModelFallback`/`savedAccounts`/`tenantWritable = false`, and a synthetic-only `managedPluginPolicy` SHA-256 schema (actual packed plugin digest integration lands in PR C).
4. **Synthetic OpenRouter route & append-only register (W03/W05):** `OPENCODE_PRODUCTION_ROUTES` adds `opencode-openrouter-byok` (`openrouter/deepseek/deepseek-v4.1-flash` — swapped on 2026-12-22 from `-Preview` `openrouter/mistralai/mistral-5-flash` per founder-approved CTO T48 & CLO L1/L3 re-audit to GA MIT open weights natively bundled in pinned OpenCode `v2.5.1` and pinned strictly to Google Cloud Vertex Verified ZDR `google-vertex/global`, zero DeepSeek PRC API and zero Phase-1 vendor outreach; `billingModel: "byok"`, `registerCellState: "UNVERIFIED"`, `registerCellRef: "openrouter-register#1"`, `euEligible: false`, `credentialShape: "env"`), mirrored against the new append-only `knowledge-base/project/specs/archive/20261223-121353-feat-openrouter-hosted-opencode/vendor-confirmations/register.md` while keeping the archived register read-only and all production routes default-deny.

## Addendum 2026-12-22 — Stage-2 PR C shared production enablement (flag-off, born-paused, `#14404`)

Stage-2 PR C implements the shared production control plane behind `FLAG_OPENCODE_OPENROUTER_BYOK=0` and `FLAG_OPENCODE_ENGINE=0` (zero live OpenRouter calls, zero customer UI, zero real credentials, zero customer data):

1. **Sibling inference broker (`W08` / CTO T43):** `soleur-opencode-broker` (`UID/GID 1002:1002`, dedicated `OPENCODE_BROKER_ENCRYPTION_KEY`, binary UDS framing `0x01`–`0x08`, esbuild bundles `infra/opencode-broker-{supervisor,sidecar,plugin}.mjs` + `infra/opencode-broker-plugin.sha256`, single upstream attempt per capability token, zero same-attempt respawn). The web container fails closed at boot (`apps/web-platform/server/index.ts`) if `OPENCODE_BROKER_ENCRYPTION_KEY` is present in its environment.
2. **Topological schema (`W44` / CTO T47a):** Migrations `207`–`211` establish `api_key_versions` (sole credential store with zero `public.api_keys` projection per T44, 15m/24h candidate TTLs, immediate ciphertext NULLing on promotion per T45, unconditional `"SBYK"` v1 envelope + canonical tuple AAD), `opencode_residency_policies` (default `eu_eligible = false`), `customer_authorization_grants` / hash-chained events / receipts (`W42`), canonical binding provenance + `agent_engine_events` v2 projection (`210`), and request-cap/usage ledger (`211`) with Art-17 anonymisation RPCs (`server/account-delete.ts`) and DSAR non-ciphertext metadata allowlist (`server/dsar-export-allowlist.ts`).
3. **Second-order sandbox & replay-loop removal (`W12`/`W13`/`W14`):** `buildOpencodeBwrapArgs` in `server/opencode-launcher.ts` defines the minimal-allowlist `bwrap` argv builder (`OPENCODE_DISABLE_MODELS_FETCH=1`, closing `G1`/`G3`/`G4`/`G6`), while runtime launcher wiring awaits Stage-3 PR D / D7 tool-isolation gating, and `server/opencode-code-adapter.ts` removes automated retry/replay loops (`ARCH-02`/`DS-02`); `apparmor-soleur-bwrap.profile` remains unmodified in PR C to avoid mutating live-host Terraform `triggers_replace` ahead of Stage-3 PR D.
4. **Host-local outbox & born-paused monitoring (`W17`/`W18`/`W41`):** Synchronous `fsync` JSONL outbox (`server/opencode-telemetry-outbox.ts`), sole synthetic producer (`server/opencode-telemetry-synthetic-writer.ts`), and unarmed `workflow_dispatch`-only deadman & quota monitors (`$0.00` external spend).

## Addendum 2026-12-24 — Stage-2.5b dark prep (`W38` + `W31` + `W39` + `W40`, `$0.00` spend, Ref `#14404`)

Stage-2.5b (PR `#14629`) completes the remaining zero-spend, dark-at-merge Stage-3 prep packages while keeping `FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, `OPENCODE_PRODUCTION_ROUTES` `UNVERIFIED`, `#14417` unenrolled, `TC_VERSION = "2.6.2"` untouched, and `status: adopting`:

1. **Additive migration `212` & `STABLE` read-back RPCs (`W38`):** `apps/web-platform/supabase/migrations/212_opencode_offboarding_state.sql` adds `opencode_offboarding_states` and WORM `opencode_offboarding_events` (RLS enabled not forced, zero policies, 26 WORM parity in `check-tom4-rls-posture.sh`), 6 `STABLE` `SECURITY DEFINER` read-back RPCs (`RETURNS SETOF` for nullable single-row reads across `208`–`212`, tenant-pinned `read_opencode_authorization_grants`, and 14-table `has_active_opencode_legal_hold_for_user`), and 3 mutating/atomic RPCs (`upsert_opencode_offboarding_state`, `set_opencode_legal_hold`, and `anonymise_opencode_all_with_legal_hold_guard` with `ORDER BY workspace_id ASC` `pg_advisory_xact_lock` serialization and inlined migration-212 anonymisation + `app.worm_bypass` reset).
2. **CLO GDPR Art. 17(3)(e) legal-hold pause (`W38`):** `server/account-delete.ts` invokes `has_active_opencode_legal_hold_for_user` fail-closed at step `1.1` (strict `typeof === "boolean"` check) before any destructive operation, emitting an Art. 12(4) pause notice citing `legal@jikigai.com` (`Jikigai operates Soleur`), and runs `anonymise_opencode_all_with_legal_hold_guard` atomically at step `3.9997`.
3. **Unified dark vs `safe_lifecycle` boundary (`W38` + `W31`):** `assertSafeLifecycleAllowed` enforces zero-row `403 provider_rollout_hidden` refusal (0 DB writes) on dark empty workspaces while keeping `GET /api/services/opencode/status`, `POST /api/services/credentials/[apiKeyVersionId]/revoke`, `POST /api/services/opencode/offboard`, and `safe_lifecycle_only` teardown UI reachable during emergency kill-switch rollbacks (`!rolloutEnabled && presence.hasAnyRows`).
4. **Server-owned copy projection, 18-frame dark UI & WS provenance lattice (`W31`):** `server/opencode-ui-copy-projection.ts` derives live route/outbox/backup/retention copy from server constants for 7 modular `components/settings/opencode/*` surfaces and `components/chat/opencode-refusal-banner.tsx`; `lib/ws-client.ts` enforces the StrictMode-safe sticky provenance lattice (`unavailable > estimated > reported`) with bounded `seenUsageEventIds` dedup and 7-code keep-socket-open OpenCode refusal parity across all 4 chat cost surfaces.
5. **Parameterized unit economics & dark support readiness (`W39` + `W40`):** `knowledge-base/finance/opencode-byok-exception-unit-economics.md`, `knowledge-base/engineering/operations/runbooks/opencode-byok-support.md`, 4 placeholder-only customer templates, and repo-wide `test/opencode-w40-support-dry-run.test.ts` complete non-code readiness at `$0.00` incremental spend.
