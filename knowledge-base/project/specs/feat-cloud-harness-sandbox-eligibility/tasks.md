# Tasks — OpenCode Cloud Sandbox Adapter

Plan: `knowledge-base/project/plans/2026-12-14-feat-opencode-cloud-sandbox-plan.md` · PR #14165 · Branch: `feat-cloud-harness-sandbox-eligibility`

## Phase 0 — Scope & eligibility paperwork

- [ ] 0.1 Amend `spec.md` (OpenCode adapter supersedes Non-Goal for OpenCode only; FR1–FR7)
- [ ] 0.2 Extend `exploration/routes-v0.md` with opencode per-provider×billing rows (all config-off)
- [ ] 0.3 Record DC-2 ruling path (ADR-030 addendum adopt vs supersede) — drafting in `decision-challenges.md`

## Phase 1 — Probes + launcher/route-config core (synthetic keys only)

- [ ] 1.1 Clean-HOME probe → `exploration/opencode-adapter-design.md` (provider census shape, subscription denial set, custom-provider verdict; ids only, no credential values)
- [ ] 1.2 `server/opencode-route-config.ts` (default-deny resolver, register mirror, residency) + `test/opencode-route-config.test.ts`
- [ ] 1.3 `server/opencode-launcher.ts` (--standalone argv pin, lease-env minimality, per-tenant roots) + `test/opencode-launcher.test.ts`
- [ ] 1.4 Dockerfile opencode pin + pin-agreement test

## Phase 2 — EngineAdapter + wiring

- [ ] 2.1 `server/opencode-code-adapter.ts` (JSON event translation, continue/cancel/erase) + test
- [ ] 2.2 `server/opencode-web-runtime.ts` + composition registration + `opencode-engine` flag (default OFF)
- [ ] 2.3 Route-decision audit event (FR7 field set)
- [ ] 2.4 `server/opencode-credential-provider.ts` (BYOK + Model-1 lease, mode-locked)

## Phase 3 — Credential gauntlet (TR1 gate)

- [ ] 3.1 Decoy-credential measurement with positive controls (env/proxy/files/argv/logs arms)
- [ ] 3.2 Record outcome in design doc; decide proxy-vs-env per provider shape
- [ ] 3.3 Leave-behind guards: sentinel census test + real-sandbox decoy probe; extend deny census via derivation only

## Phase 4 — Egress split hardening

- [ ] 4.1 Per-route exact-host egress allowlist (proxy), Bash egress denied
- [ ] 4.2 Residency refusal test (EU + ineligible provider → typed, zero spawns)
- [ ] 4.3 Sandbox deny-read of per-tenant opencode roots

## Phase 5 — Enablement gates (per route, config-only)

- [ ] 5.1 ADR-030 addendum adopted; new OpenCode-engine ADR; C4 model/views + `c4-count-parity` green
- [ ] 5.2 Per route: CONFIRMED cell + gauntlet + #9773/equivalent recorded in qualification evidenceRef before flip
