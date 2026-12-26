---
feature: feat-d7-9773-per-tenant-executor-wbs
plan: knowledge-base/project/plans/2026-12-26-feat-d7-9773-wave0-zero-spend-probes-and-blueprints-plan.md
spec: knowledge-base/project/specs/feat-d7-9773-per-tenant-executor-wbs/spec.md
wbs: knowledge-base/engineering/operations/references/d7-9773-per-tenant-executor-wbs-v1.0.md
lane: cross-domain
brand_survival_threshold: single-user incident
issues: [9773, 9842]
related_epic: 14404
date: 2026-12-26
---

# Tasks: `#9773` `D7` Wave-0 Zero-Spend Probes, Counsel/DPIA Brief, and `S4` `RemoteQuery` Blueprint

## Phase 1: `D7-01` Exact-Image OpenCode v2.5.1 Runtime Probe & Empirical Run (`$0.00`)

- [x] 1.1 Write failing app-local Vitest tests in `apps/web-platform/test/opencode-exact-image-probe.test.ts` (Guard 2: refusal + affirmative `G5` classification, `expected_gap` anti-vacuity, missing-gap rejection, `renderExactImageProbeMarkdown`, RFC 2606 / `.invalid` hostnames only)
- [x] 1.2 Implement `apps/web-platform/scripts/opencode-exact-image-probe.mjs` (`--image <ref>`, `--markdown`, fail-closed image-completeness preflight, `seccomp-bwrap.json`, `--user 1001:1001`, `--init`, `--ulimit core=0`, `--network=none`, stripped child env, `SIGINT`/`SIGTERM` `docker rm -f` cleanup, ephemeral container `/tmp` tmpfs, JSDoc-typed pure exports, `G1`–`G7` probes with positive controls & host posture metadata)
- [x] 1.3 Register `scripts/opencode-exact-image-probe.mjs` in `apps/web-platform/test/c4-render-argv-fixture.test.ts` (`EXPECTED_SITES`)
- [x] 1.4 Run `node apps/web-platform/scripts/opencode-exact-image-probe.mjs --image ghcr.io/jikig-ai/soleur-web-platform:v0.478.7` locally (`$0.00`, `--network=none`) and write empirical report `knowledge-base/project/specs/feat-d7-9773-per-tenant-executor-wbs/evidence/d7-01-exact-image-probe-report.md` (incl. `HEAD` SHA, image `RepoDigest`/`BUILD_SHA`, `Dockerfile`/`opencode-broker-*` diff since `v0.478.7`, host posture, and WBS `.mts` -> `.mjs`+`.test.ts` path note)

## Phase 2: `D7-06` `RemoteQuery` Wire Contract & Split Blueprint (TDD First)

- [x] 2.1 Write failing app-local Vitest tests in `apps/web-platform/test/executor-remote-query-contract.test.ts` (Guard 1: all 8 `ControlToExecutorMessage` incl. `tool_rpc_result` & opaque `jwt_refresh`, all 7 `ExecutorToControlMessage`, inbound parse + outbound serialize secret-key & secret-value-prefix rejection, unknown-field & prototype-key rejection, `MAX_DEPTH = 32` & cycle guard, benign `*_tokens`/`tokenUsage` must-PASS, required `persona` & `workspaceId`, `gateKind`/`requestId`/`deadlineMs`, `CloseQueryReason`, `toRemoteQueryInitPayload()` closure stripping)
- [x] 2.2 Implement `apps/web-platform/server/executor-remote-query-contract.ts` as a pure erasable-TS leaf module (named exports only, zero `any`, exhaustive `never` switches, zero `@/` or relative runtime imports, zero Supabase/Sentry/encryption imports, zero literal `createServiceClient`/`getServiceClient` strings even in comments/TSDoc)
- [x] 2.3 Inspect `apps/web-platform/server/cc-dispatcher.ts` › `realSdkQueryFactory` & `apps/web-platform/server/soleur-go-runner.ts` › `QueryFactory`/`QueryFactoryArgs`/`CloseQueryReason` and author `knowledge-base/project/specs/feat-d7-9773-per-tenant-executor-wbs/evidence/d7-06-s4-remote-query-split-blueprint.md` (control-plane vs executor boundaries, all 5 closure sinks, `ADR-325` egress-chain custody, approval timeout/disconnect cleanup, `#4767` cwd invariants, `.service-role-allowlist` second-bundle plan, and `D7-01` findings)

## Phase 3: `D7-02` External French Counsel Brief (`ePrivacy Q-1`) & Full Art. 35(7) DPIA Draft Pack

- [x] 3.1 Audit `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md` (Sections 2, 5, 6, 7(C), 11, 13, 15, 16), `knowledge-base/legal/data-processing-agreement-template.md`, `docs/legal/gdpr-policy.md` §9, and `apps/web-platform/app/api/checkout/route.ts`
- [x] 3.2 Author `knowledge-base/project/specs/feat-d7-9773-per-tenant-executor-wbs/evidence/d7-02-counsel-brief-and-dpia-draft.md` (re-derived `#9853` State C external French counsel `ePrivacy Q-1` brief aligned 1:1 with data-flow table + `r9` `hel1` `cpx32` + Anthropic/OpenRouter hops; full Art. 35(7)(a)–(d) + Art. 35(9) + Art. 36 DPIA draft incl. overdue `PA-38` + standalone LIA + §9 limbs (a)+(d); all 9 `C-1`–`C-9` gates; DPA Schedule 4 `TOM 19` + `TOM 18` + Scope Item 4 draft wording; `#9852`/`#9851`/`N1` pre-commercial checklist; symbol-only code citations; zero edits to frozen Stage-3 legal files)

## Phase 4: Verification, Lint & Ratchet Gates

- [x] 4.1 Run affected Vitest suites (`executor-remote-query-contract.test.ts`, `opencode-exact-image-probe.test.ts`, `c4-render-argv-fixture.test.ts`, `eslint-config.test.ts`, `repo-wide-containment.test.ts`, `docker-context-import-containment.test.ts`, `credential-broker/inject-host-census.test.ts`), `npx tsc --noEmit`, and `npm run lint` in `apps/web-platform`
- [x] 4.2 Run repo hygiene & contract gates (`apps/web-platform/scripts/lint-fixture-content.mjs`, `scripts/lint-trap-tempfile-ownership.py --check-highwater`, `scripts/lint-guard-contract.py`, `apps/web-platform/scripts/service-role-allowlist-gate.sh`, `scripts/lint-legal-registers.sh`, `plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh`, `/usr/bin/node` `discoverability_test.command`, and `git diff --name-only $(git merge-base origin/main HEAD)..HEAD` frozen-file audit) + CI's required `test` check on the pushed head
