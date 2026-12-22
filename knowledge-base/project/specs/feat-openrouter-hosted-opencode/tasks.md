---
feature: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
stage: stage-1-pr-b
created: 2026-12-22
plan: knowledge-base/project/plans/2026-12-18-feat-openrouter-onboarding-for-hosted-opencode-plan.md
spec: knowledge-base/project/specs/feat-openrouter-hosted-opencode/spec.md
wbs: knowledge-base/project/specs/feat-openrouter-hosted-opencode/wbs-estimate.md
---

# Tasks: OpenRouter Onboarding for Hosted OpenCode — Stage-1 PR B

> **Stage boundary (CTO `OD-01-tech`, founder-confirmed 2026-12-22):** This checklist authorizes **Stage-1 PR B only** (`W01`–`W06` + `T46` pure-leaf `rolloutHidden` UI filter; flag-off synthetic-only, `$0.00` external spend, zero real/test credentials, zero live OpenRouter/Mistral calls per `#14491`/D10, zero migrations `207`–`211`, zero operative `W42` writer, zero customer OpenRouter UI). Stage-2 PR C, Stage-3 PR D, and Stage-4 (`D9`/`D10-RQ`/`D10-IMP`/`W45-NNNN`) remain **HELD** pending `§PR B` actuals recalibration, `D6` vendor replies (`L1`/`L3`/`L4`), `#14514` (`OD-08`), and downstream gates.

## Phase 1: Stage-1 PR B Setup & Actuals Shell

- [x] 1.1 Run Phase 0.5 preflight checks, re-take worktree lease, and merge `origin/main` cleanly into `feat-openrouter-hosted-opencode`
- [x] 1.2 Create `knowledge-base/project/specs/feat-openrouter-hosted-opencode/tasks.md` scoped strictly to Stage-1 PR B (`W01`–`W06` + `T46`) with explicit holds on PR C/D/Stage-4
- [x] 1.3 Create the append-only `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/actuals.md` shell (`§PR B`, `§PR C`, `§PR D`, `§Ongoing operations`, `§W45-NNNN` headings; zero fabricated values)

## Phase 2: W01 + T46 — Provider Union/Config, Pure-Leaf UI Guard, Write-Gate & Decoy Port

- [x] 2.1 **RED (`W01`/`W06`):** Write failing tests first in `test/providers.test.ts` (`PROVIDER_CONFIG` 15→16, `SERVICE_PROVIDERS` 13→14, `CONNECTED_SERVICES_UI_PROVIDERS` 13, `EXCLUDED_FROM_SERVICES_UI` unchanged), `test/components/settings/connected-services-content.test.tsx` (13 visible cards, zero OpenRouter card), `test/opencode-broker-decoy.test.ts` (deterministic network-free decoy port, no-fallback, malformed/rejected inputs), and `test/api-services-openrouter.test.ts` (forged direct POST denied before `validateToken`/encryption/upsert, non-owner/unauthenticated DELETE denied, owner safe-lifecycle DELETE unaffected with flags off, `/api/keys` unchanged)
- [x] 2.2 **GREEN (`W01` + `T46`):** Widen `Provider` in `apps/web-platform/lib/types.ts` with `"openrouter"`; update `apps/web-platform/server/providers.ts` keeping `EXCLUDED_FROM_SERVICES_UI` untouched and `VALUE_SAFE_PATH` pure (`rolloutHidden?: true` on `ProviderConfig`, `openrouter` marked `rolloutHidden: true`, export `CONNECTED_SERVICES_UI_PROVIDERS`)
- [x] 2.3 **GREEN (`T46`):** Apply the minimal 2-line fail-closed `CONNECTED_SERVICES_UI_PROVIDERS` filter in `apps/web-platform/components/settings/connected-services-content.tsx` (13 visible cards, zero OpenRouter UI) and verify `bash apps/web-platform/scripts/constraint-gates.sh`
- [x] 2.4 **GREEN (`W01`):** Add server-side write-gate refusal for rollout-hidden OpenRouter in `apps/web-platform/app/api/services/route.ts` POST before `validateToken`/encryption/upsert (keeping safe owner DELETE independent of rollout gate and `server/token-validators.ts` untouched)
- [x] 2.5 **GREEN (`W01`):** Create deterministic network-free synthetic validation port `apps/web-platform/server/opencode-broker-decoy.ts` (do NOT create `server/opencode-inference-broker.ts` in PR B)

## Phase 3: W02 — Dedicated Legacy-Consumer Exclusion & Independent Deny Census

- [x] 3.1 **RED (`W02`/`W06`):** Add failing tests in `test/agent-env.test.ts`, `test/agent-sandbox-credential-deny.test.ts`, `test/sandbox-credential-deny-argv.test.ts`, `test/agent-runner-tools.test.ts`, `test/agent-runner-byok-migration.test.ts`, and `test/web-egress.test.ts` proving `OPENROUTER_API_KEY` is excluded from legacy Claude injection (`ALLOWED_SERVICE_ENV_VARS` / `getUserServiceTokens` / legacy prompt) without using `EXCLUDED_FROM_SERVICES_UI`, while explicitly retained in the legacy sandbox tool deny census
- [x] 3.2 **GREEN (`W02`):** Define dedicated hosted-OpenCode-only legacy exclusion (`LEGACY_EXCLUDED_SERVICE_PROVIDERS` / `LEGACY_EXCLUDED_SERVICE_ENV_VARS`) in dependency-free `apps/web-platform/server/agent-auth-env-vars.ts`, wire it into `apps/web-platform/server/agent-env.ts` (split injection allowlist from tool deny census), `apps/web-platform/server/agent-runner.ts` (skip excluded providers in `getUserServiceTokens`, engine-specific availability copy), and `apps/web-platform/server/agent-runner-sandbox-config.ts` (preserve `OPENROUTER_API_KEY` in both default and web-egress tool deny censuses)

## Phase 4: W04 — Non-Secret Atomic Versioned Model-Config Writer

- [x] 4.1 **RED (`W04`/`W06`):** Write failing tests in `apps/web-platform/test/opencode-model-config.test.ts` covering atomic temp+fsync+rename write, mode `0600`, realpath/containment refusal on symlink escape, deterministic SHA-256 config digest, synthetic broker-plugin SHA-256 digest + managed-policy integrity schema, rename-failure injection leaving no partial/corrupt target, and rejection of tenant-writable config overrides, saved accounts, unapproved plugins, discovery substitution, and default-model fallback
- [x] 4.2 **GREEN (`W04`):** Implement `apps/web-platform/server/opencode-model-config.ts` (non-secret constrained server-owned atomic versioned writer with synthetic broker-plugin digest/integrity schema only; actual packed plugin digest integration deferred to PR C)

## Phase 5: W03 & W06 — Synthetic OpenRouter Route, Fixtures, Evidence & Suites

- [x] 5.1 **RED (`W03`/`W06`):** Add failing synthetic OpenRouter tests across `test/opencode-route-config.test.ts`, `test/opencode-credential-provider.test.ts`, `test/opencode-credential-gauntlet.test.ts` (synthetic arm only), `test/opencode-launcher.test.ts`, `test/opencode-code-adapter.test.ts`, `test/opencode-web-runtime.test.ts`, `test/server/settings-agent-engine-route.test.ts`, and `test/server/settings-agent-engine-opencode-eligibility.test.ts`, plus generic owner DELETE/erase tests requiring no W43 schema
- [x] 5.2 **GREEN (`W03`):** Add the synthetic OpenRouter BYOK route (`opencode-openrouter-byok`, candidate model `openrouter/mistralai/mistral-5-flash`, `OPENROUTER_API_KEY`, `registerCellState: "UNVERIFIED"`, `euEligible: false`, default-deny preserved) to `apps/web-platform/server/opencode-route-config.ts` and synthetic record/qualification fixtures for `opencode-egress-evidence.ts` / `agent-engine-reviewed-definitions.ts` without enabling any production route or customer data class
- [x] 5.3 **GREEN (`W06`):** Run all affected PR B vitest suites, count/census mutation checks, and app-rooted typecheck/lint/constraint-gates; supply genuine raw results to `W03`

## Phase 6: W05 — Synthetic ADR/C4/Docs, Vendor Register & Actuals Recording

- [x] 6.1 Update `knowledge-base/engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md` and `ADR-272-agent-credential-isolation-via-sandbox-credentials-deny.md` with dated Stage-1 PR B synthetic addenda (append-only; archived files read-only)
- [x] 6.2 Update `knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `c4-model.md`, regenerate `model.likec4.json` via `bash scripts/regenerate-c4-model.sh`, and run C4 freshness/parity tests
- [x] 6.3 Update `knowledge-base/project/components/web-platform.md` and `knowledge-base/project/README.md`
- [x] 6.4 Create append-only `knowledge-base/project/specs/feat-openrouter-hosted-opencode/vendor-confirmations/register.md` (`UNVERIFIED` cells + archived-predecessor link, zero fabricated responses) and draft `vendor-confirmations/letters/openrouter.md` (draft only; unsent)
- [x] 6.5 Append genuine measured `W01`–`W06` estimated-versus-actual effort and variance rows to `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/actuals.md` `§PR B` (zero fabricated values, zero summed allowances)

## Phase 7: Quality Gates, Review, Compound & PR B Finalization

- [x] 7.1 Run full PR B verification battery: affected vitest suites, `tsc --noEmit`, `eslint`, `scripts/constraint-gates.sh`, `lint-fixture-content.mjs`, C4 parity tests, `lint-ratchet.py`, and `soleur:gdpr-gate` check
- [x] 7.2 Commit & push Stage-1 PR B to `origin/feat-openrouter-hosted-opencode`, run independent `soleur:review` and fix findings inline, run `soleur:compound`, and update `session-state.md`
- [x] 7.3 Emit end-of-work Resume Prompt with PR B actuals summary and held PR C/D/vendor-outreach gates

## Held Downstream Stages (NOT Authorized in This Task Run)

- [ ] **HOLD — Stage-2 PR C (`W07`–`W26`, `W41`–`W44`):** Blocked on `§PR B` actuals recalibration, `W10` measurement protocol, `W12` exact-image measured-gap census, `W18` ongoing ops unit rate, and operator/CTO production envelope
- [ ] **HOLD — Stage-3 PR D (`W27`–`W40`):** Blocked on CLO `L1`–`L3` external `D6` replies (2027-01-03 keep-vs-swap gate / 2027-01-10 OpenRouter DPA), `#14491`/D10, `#14514` (`OD-08`), `§PR B`/`§PR C` recalibration, live-browser WCAG 2.2 AA QA (`UX-A11Y`), Supabase/Hetzner backup verification (`OD-12`), and COO/CFO `OD-09`/`OD-10`/`OD-13` clearances
- [ ] **HOLD — Stage-4 (`D9`, `D10-RQ`, `D10-IMP`, future `W45-NNNN`):** Separately gated per `OD-03` and `Q05C`
