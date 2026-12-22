---
feature: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
stage: stage-2-pr-c
created: 2026-12-22
updated: 2026-12-22
plan: knowledge-base/project/plans/2026-12-18-feat-openrouter-onboarding-for-hosted-opencode-plan.md
spec: knowledge-base/project/specs/feat-openrouter-hosted-opencode/spec.md
wbs: knowledge-base/project/specs/feat-openrouter-hosted-opencode/wbs-estimate.md
---

# Tasks: OpenRouter Onboarding for Hosted OpenCode — Stage-1 PR B (Done) & Stage-2 PR C (Authorized)

> **Stage boundary (founder-authorized 2026-12-22):** Stage-1 PR B (`W01`–`W06` + `T46`) is complete and verified. Stage-2 PR C (`W07`–`W26`, `W41`–`W44` — shared production enablement, strictly flag-off, born-paused monitors, `$0.00` external spend, zero real/test credentials, zero customer data, zero customer OpenRouter UI, zero live OpenRouter API calls, zero live-host infrastructure mutations, zero `W45` artifacts/hours) is authorized. Stage-3 PR D (`W27`–`W40`) and Stage-4 (`D9`/`D10-RQ`/`D10-IMP`/`W45-NNNN`) remain **HELD**.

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

## Stage-2 PR C: Shared Production Enablement (Authorized 2026-12-22 — Flag-Off, Born-Paused, `$0.00` Spend)

### Wave C1: Canonicalization, Topological Migrations 207–211 (`W44`), Custody (`W43`), Residency (`W11`), Customer Authorization (`W42`), & Cap Ledger (`W09`)

- [x] C1.1 **RED→GREEN (`W07` canonicalizer):** Create `apps/web-platform/server/opencode-canonicalization.ts`, synthesized vectors in `apps/web-platform/test/fixtures/opencode-canonicalization/`, and `apps/web-platform/test/opencode-canonicalization.test.ts` (RFC 8785 + SHA-256 + duplicate-key rejection)
- [x] C1.2 **RED→GREEN (`W44`):** Author topological migrations `207`–`211` (up, down with `SET LOCAL lock_timeout` + hottest-table-last + exposure/history refusal, verify sentinels, and `test/supabase-migrations/207..211-*.test.ts`), register authenticated-callable `SECURITY DEFINER` RPCs in `test/rls-fuzz/rpc-cases.ts`, wire Art-17 `anonymise_*` RPCs in `server/account-delete.ts` + `test/account-delete.test.ts`, wire DSAR metadata allowlist/exclusions in `server/dsar-export-allowlist.ts` + `server/dsar-export.ts`, and create `evidence/rollout-matrix.md`
- [x] C1.3 **RED→GREEN (`W43` custody & lifecycle):** Extend `server/byok.ts` (`encryptOpencodeBrokerKey` / `decryptOpencodeBrokerKey` unconditional `"SBYK"` + canonical tuple AAD + `{ authTagLength: 16 }` under `OPENCODE_BROKER_ENCRYPTION_KEY`) + `test/byok.test.ts`; implement `server/opencode-credential-lifecycle.ts` + `test/opencode-credential-lifecycle.test.ts` (T44 sole `api_key_versions`, T45 15m/24h TTLs, single-live-candidate supersession, immediate ciphertext NULLing on promotion, no automated rollback without `credential_lifecycle`)
- [x] C1.4 **RED→GREEN (`W11` residency):** Implement `server/opencode-residency-policy.ts`, `app/api/admin/opencode-residency/route.ts`, and `test/opencode-residency-policy.test.ts` (missing/malformed = `UNKNOWN`, `euEligible = false`, expected-version locking)
- [x] C1.5 **RED→GREEN (`W42` customer authorization):** Implement `server/customer-authorization.ts`, `app/api/services/candidates/route.ts`, `app/api/services/candidates/[credentialId]/route.ts` (pre-body `credential_validation`), `app/api/services/candidates/[credentialId]/inference-authorization/route.ts`, `app/api/services/grants/[grantId]/withdraw/route.ts`, update `app/api/services/route.ts`, write `test/customer-authorization.test.ts` + `test/api-services-candidates.test.ts`, and record genuine evidence in `evidence/w42-authorization.md`
- [x] C1.6 **RED→GREEN (`W09` cap ledger & budget):** Implement `server/opencode-cap-ledger.ts`, `app/api/admin/opencode-budget/route.ts`, `test/opencode-cap-ledger.test.ts` (CFO equation `A`, `A−R`, headroom `R−A = −(A−R)`, T29 transition matrix, operation-scoped idempotency, post-dispatch unknown exposure hold)

### Wave C2: Sibling Broker (`W08`) & Runtime Binding, Dispatch, Projections (`W07`, `W14`, `W15`, `W16`, `W19`, `W20`)

- [x] C2.1 **RED→GREEN (`W08` sibling broker & plugin):** Implement `server/opencode-broker-contract.ts` (binary UDS codec `0x01`–`0x08`, ARCH-04 union + `credential_lifecycle_required`), `server/opencode-broker-client.ts`, `server/opencode-broker-supervisor.ts`, `server/opencode-broker-sidecar.ts`, `server/opencode-broker-plugin.ts`, `server/opencode-inference-broker.ts` (wiring-only 6 exports), `scripts/build-opencode-broker-bundles.mjs`, `package.json` (`build:opencode-broker`, zero dep changes), `Dockerfile` (`1002:1002` + bundles/plugin), `server/index.ts` (fail-closed if `OPENCODE_BROKER_ENCRYPTION_KEY` present), and all 6 broker suites
- [x] C2.2 **RED→GREEN (`W07`, `W14`, `W15`, `W16`, `W19`, `W20`):** Update `agent-engine-binding.ts`, `opencode-launcher.ts`, `opencode-code-adapter.ts` (remove replay loops), `lib/feature-flags/server.ts` (`isOpencodeOpenRouterByokEnabled()` default-off), `.env.example`, `lib/types.ts`, `lib/ws-zod-schemas.ts`, plus `test/opencode-usage-provenance.test.ts` & legacy consumer parity tests

### Wave C3: Observability, Host-Local Outbox, Born-Paused Monitors & Independent Telemetry (`W17`, `W18`, `W41`)

- [x] C3.1 **RED→GREEN (`W17` outbox & scrubbing):** Update `sentry-scrub.ts`, `pii-redact.ts`, `sensitive-keys.ts`, `lib/routes.ts` (narrow `PUBLIC_PATHS`); implement `server/opencode-telemetry-outbox.ts` + `test/opencode-production-observability.test.ts` + `test/opencode-observability-op-contract.test.ts`
- [x] C3.2 **RED→GREEN (`W41` & `W18` born-paused):** Implement `server/opencode-telemetry-synthetic-writer.ts`, `app/api/internal/opencode-telemetry-synthetic/route.ts`, unarmed `workflow_dispatch`-only `.github/workflows/scheduled-opencode-telemetry-{deadman,quota}.yml` (`$0.00`), `scripts/opencode-telemetry-{deadman-writer,deadman-reader,deadman-alert,quota-monitor}.sh` + `.test.sh` (passing shell & fixture ratchets), 7 runbooks (`opencode-{cap-reconciliation,telemetry-outbox,telemetry-deadman,telemetry-quota,production-observability,capacity,scratch-rehearsal}.md`), and genuine `evidence/{w41-outage-matrix,telemetry-quota}.md`

### Wave C4: Sandbox Closures/Qualification (`W12`/`W13`), Capacity Benchmark (`W10`), Delivery Probes (`W21`/`W22`/`W23`), Docs & Verification (`W24`/`W25`/`W26`)

- [x] C4.1 **RED→GREEN (`W12`/`W13`):** Close exact-image gaps `G1`/`G3`/`G4`/`G6` in `opencode-launcher.ts` (single-level minimal-allowlist bwrap + `OPENCODE_DISABLE_MODELS_FETCH=1`; `apparmor-soleur-bwrap.profile` intentionally held out of PR C to avoid live-host `server.tf:3034` provisioner mutation) and record genuine results in `evidence/shared-sandbox-equivalent.md`
- [x] C4.2 **RED→GREEN (`W10`):** Implement `apps/web-platform/scripts/opencode-capacity-measure.mts` + `test/opencode-cap-ledger-capacity.test.ts` and record genuine `--mode=host-local` benchmark results in `evidence/w10-capacity-results.md` (`--mode=supabase-ebs` fail-closed exit `3` when unset)
- [x] C4.3 **RED→GREEN (`W21`/`W22`/`W23`):** Add CTO `T47c` generic `time_namelookup`/`time_connect=0` discrimination to `cron-egress-enforce-probe.sh` + 6 behavioral negative tests in `.test.sh` (115/115 pass), update `runbooks/cron-egress-blocked.md`, and verify `fresh-host-boot-trail.test.sh` (86/86 pass; zero `W45` artifacts)
- [x] C4.4 **GREEN (`W24`/`W25`/`W26`):** Update `ADR-349`, `ADR-272`, `ADR-029`, `ADR-030`, `ADR-041`, `model.c4`, `views.c4`, regenerate `model.likec4.json`, `nfr-register.md`, `security-sentinel.md`, dark-at-merge legal lockstep (`docs/legal/`, Eleventy mirrors, `compliance-posture.md`, `legal-doc-shas.ts`); pass full verification (`tsc --noEmit`, ESLint, `constraint-gates.sh`, 50 Vitest suites, `gdpr-gate`, shell/fixture/infra/secret ratchets, 3 byte-identical `.pen` hashes); append genuine `§PR C` actuals to `evidence/actuals.md`; commit, push draft PR, run independent multi-seat `soleur:review`, fix findings, verify CI, and emit Resume Prompt

## Held Downstream Stages (NOT Authorized in This Task Run)

- [ ] **HOLD — Stage-3 PR D (`W27`–`W40`):** Blocked on internal CLO post-`2027-01-10` live public OpenRouter DPA check, internal `#14491` owner classification (if Jikigai-owned test key used), `#14514` (`OD-08`), `§PR B`/`§PR C` recalibration, `W10` capacity PASS on Supabase EBS-backed compute, live-browser WCAG 2.2 AA QA (`UX-A11Y`), Supabase/Hetzner backup verification (`OD-12`), and COO/CFO `OD-09`/`OD-10`/`OD-13` clearances
- [ ] **HOLD — Stage-4 (`D9`, `D10-RQ`, `D10-IMP`, future `W45-NNNN`):** Separately gated per `OD-03` and `Q05C` (zero `W45` artifacts/hours in PR C)
