---
title: "feat(executor): #9773 D7 Wave-0 zero-spend exact-image probe, counsel/DPIA brief, and S4 RemoteQuery split blueprint"
type: feat
priority: p1-high
domain: engineering
date: 2026-12-26
slug: feat-d7-9773-wave0-zero-spend-probes-and-blueprints
branch: feat-d7-9773-per-tenant-executor-wbs
issue: 9773
closes: []
related_issues: [9773, 9842, 9846, 9851, 9852, 9853, 14404]
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# feat(executor): `#9773` `D7` Wave-0 Zero-Spend Exact-Image Probe, Counsel/DPIA Brief, and `S4` `RemoteQuery` Split Blueprint

## Overview

Wave-0 (`$0.00` incremental spend, zero live host mutations, zero flag flips, zero edits to frozen Stage-3 legal files or WBS v2.5 `W01`–`W45`) execution plan for standalone `#9773` (`D7` — Per-Tenant Executor Topology, `Ref #9842`, `Ref #14404`) derived from the `2026-12-26` brainstorm ([2026-12-26-d7-9773-per-tenant-executor-wbs-brainstorm.md](file:///data/git-repositories/jikig-ai/soleur/.worktrees/feat-d7-9773-per-tenant-executor-wbs/knowledge-base/project/brainstorms/2026-12-26-d7-9773-per-tenant-executor-wbs-brainstorm.md)), spec ([spec.md](file:///data/git-repositories/jikig-ai/soleur/.worktrees/feat-d7-9773-per-tenant-executor-wbs/knowledge-base/project/specs/feat-d7-9773-per-tenant-executor-wbs/spec.md)), and standalone bottom-up WBS v1.0 ([d7-9773-per-tenant-executor-wbs-v1.0.md](file:///data/git-repositories/jikig-ai/soleur/.worktrees/feat-d7-9773-per-tenant-executor-wbs/knowledge-base/engineering/operations/references/d7-9773-per-tenant-executor-wbs-v1.0.md)).

Per operator-selected **Approach B (Front-Loaded Parallel Spike & Counsel Track)**, this plan delivers the three zero-spend Wave-0 foundation packages in cleanly separated per-package commits on PR `#14727`:

1. **`D7-01` (Exact-Image OpenCode v2.5.1 Runtime Probe & `G1`–`G7` Evidence):** Deterministic Node ESM exact-image probe (`apps/web-platform/scripts/opencode-exact-image-probe.mjs`), hermetic app-local Vitest contract/mutation suite (`apps/web-platform/test/opencode-exact-image-probe.test.ts`), and executed empirical probe report (`evidence/d7-01-exact-image-probe-report.md`) run against the verified exact production image (`--image ghcr.io/jikig-ai/soleur-web-platform:v0.478.7` locally cached at `$0.00`, with fail-closed image-completeness preflight and explicit host-posture metadata).
2. **`D7-02` (External French Counsel `ePrivacy Q-1` & Full Art. 35(7) DPIA Internal Brief + `#9851`/`#9852`/`#9853` Draft Pack):** Ready-to-send counsel brief and full Art. 35(7) DPIA/TOM-19 working draft (`evidence/d7-02-counsel-brief-and-dpia-draft.md`), fully re-derived against `2026-11-18-dpia-rescreen-egress-credential-injector.md` (Sections 2, 5, 6, 7(C), 11, 13, 15, 16 including `PA-38`, `r9`, all 9 State-C gates `C-1`–`C-9`, GDPR Policy §9 limbs (a)+(d), and Scope Item 4) while keeping every frozen Stage-3 legal file at zero diff.
3. **`D7-06` (`S4` `#9846` `RemoteQuery` Protocol Contract & 4,367-Line `realSdkQueryFactory` Split Blueprint):** Pure, dark, erasable-TS leaf wire contract (`apps/web-platform/server/executor-remote-query-contract.ts`), app-local TDD Vitest suite (`apps/web-platform/test/executor-remote-query-contract.test.ts`), and source-verified call-site decomposition blueprint (`evidence/d7-06-s4-remote-query-split-blueprint.md`) for `apps/web-platform/server/cc-dispatcher.ts` › `realSdkQueryFactory` behind `soleur-go-runner.ts` › `QueryFactory` (covering all 5 closure sinks, `ADR-325` egress-chain custody, `#4767` workspace/cwd invariants, and `CloseQueryReason` lease semantics).

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; no UI or App Router routes touched in this Wave-0 plan)

## User-Brand Impact

- **If this lands broken, the user experiences:** False qualification evidence in `D7-01` (masking real `opencode v2.5.1` `/proc`, plugin-hook, or `bwrap` `G1`–`G7` defects), an incomplete `D7-02` counsel/DPIA brief that misses `ePrivacy Q-1`, `PA-38`, or `TOM 19` gaps, or an unsafe `D7-06` `RemoteQuery` wire schema that leaks plaintext credentials or drops `#4767` workspace/cwd invariants in Wave 1.
- **If this leaks, the user's data / credentials / workflow is exposed via:** Wave 1 shipping a per-tenant executor built atop an unverified `opencode v2.5.1` runtime assumption or a secret-bearing `RemoteQuery` payload — causing cross-tenant heap/credential/filesystem escape under arbitrary repo-local Bash (`G7`).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Carried forward verbatim from the `2026-12-26` brainstorm (Phase 0.1 auto `USER_BRAND_CRITICAL=true`); `requires_cpo_signoff: true` (CPO reviewed and signed off in the `2026-12-26` brainstorm; `soleur:engineering:review:user-impact-reviewer` runs at review time).

## Research Insights

### Premise Validation (Phase 0.6)

- Verified live `2026-12-26` on `origin/main` (`a225717426`): `#9773` OPEN, `#9842` OPEN (15 open spikes `S0`–`S13`, 3 open legal `#9851`–`#9853`, open ADR `#9854`), `#14404` OPEN, `#14514` CLOSED, `#14491` CLOSED, `#14416` OPEN (`2027-01-03`/`2027-01-10`), `#14417` OPEN unenrolled, PR `#9832` MERGED, PR `#14703` MERGED (`ADR-325` Arm D: Decision 3 NOT discharged, `hasNameConstraints: false`).
- Collision precheck (`collision-precheck.sh`): `#9773` matches only this PR (`#14727`); `#9842` matches `#14727` and unrelated stale draft PR `#10533` (`feat-space-sandbox-spike-candidate`, updated `2026-11-01`, zero file overlap).
- Local toolchain & cached image verified: Docker `29.10.1` with cached `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7` (`uid=1001`, `soleur-broker` `UID 1002`, `/usr/local/bin/opencode` v2.5.1, `/usr/local/share/soleur/opencode-broker-plugin.*`, `/app/infra/opencode-broker-supervisor.mjs`), Node `v26.15.1` (`/usr/bin/node` `v26.13.1`), Bun `1.5.0`, `c4-count-parity.test.sh` `13/13 PASS`. Local host is `Linux 7.3.10-5-omarchy` with no AppArmor (`/sys/kernel/security/apparmor/profiles` absent).

### Mechanism Minimality — Property List & Cut List (Phase 0.6b)

**Property List:**
1. `P1`: Empirically prove what `/usr/local/bin/opencode` v2.5.1 + `bwrap` + `soleur-broker` (`UID 1002`) actually do inside the exact production image across `G1`–`G7`, with positive controls proving every probe can fail and honest host-posture metadata.
2. `P2`: Give external French counsel (`D7-02b`) a self-contained, source-verified brief for `#9853` State C (`ePrivacy Q-1` re-derived from Sections 2/15/16 + full Art. 35(7) DPIA incl. `PA-38` + DPA Schedule 4 `TOM 19` draft) without touching any frozen Stage-3 legal file.
3. `P3`: Lock a strict, credential-free `RemoteQuery` wire contract (both inbound parse and outbound serialize chokepoints) + exact call-site split map of the ~4,367-line `realSdkQueryFactory` before Wave-1 implementation begins.

**Cut List (mechanisms rejected before research/design):**
- Bare local `docker build --target runner` -> blocked locally on 4 missing release inputs (`crane`, `_plugin-vendored`, Sentry release args, 10.8 GB rebuild) -> replaced with `--image <ref>` primary mode (cached exact image `v0.478.7` + digest/SHA drift check + mandatory image-completeness preflight).
- Editing `apps/web-platform/server/opencode-launcher.ts` to wire `buildOpencodeBwrapArgs()` now -> buys no `single-user incident` property (leaves `G7` `ptrace` + `roots.dataDir` + shared kernel open) -> cut; stays dark until Wave 1 (`D7-11`).
- Editing `apps/web-platform/infra/apparmor-soleur-bwrap.profile` -> triggers `web-1` `triggers_replace` SSH mutation without closing shared-kernel exposure -> cut.
- Touching `docs/legal/*` or `knowledge-base/legal/*-register.md` -> violates Stage-3 `W32` freeze -> cut; all legal drafts live strictly in `specs/feat-d7-9773-per-tenant-executor-wbs/evidence/`.
- Provisioning a Hetzner VM or retaining counsel in this PR -> violates `$0.00` spend cap without per-spend authorization -> cut; queued cleanly as explicit operator gates `D7-02b` and `D7-03`.

### Research Reconciliation — Spec vs. Codebase

| Prior Artifact / Spec Claim | Verified Reality at `HEAD a225717426` | Plan Response |
|---|---|---|
| PR `#9832` spec (`2026-10-09`): `realSdkQueryFactory` is `~1,360` lines | `apps/web-platform/server/cc-dispatcher.ts` is `7,015` lines; `realSdkQueryFactory` starts at line `2516` (`~4,367` lines) with 5 `QueryFactoryArgs` closure sinks and `ADR-325` egress-chain wiring | `D7-06` maps every current call-site block, closure sink, `CloseQueryReason` policy, and egress-chain boundary directly from `HEAD` |
| `evidence/shared-sandbox-equivalent.md`: `G1`/`G3`/`G4`/`G6` closed at source/unit level | `buildOpencodeBwrapArgs()` is unwired; `soleur-opencode-broker` has `0` infra lines and no `SO_PEERCRED` check; `opencode-model-config.ts` locks `synthetic === true`; `infra/seccomp-bwrap.json` allows `ptrace`/`process_vm_readv` | `D7-01` probes exact production image under `seccomp-bwrap.json` + `--network=none` + masked `/proc`, recording honest `pass` vs `expected_gap` and host `apparmorPosture`/`yamaPtraceScope` |
| `expenses.md` raw summary (`4/10` Hetzner slots, `29` Sentry crons) | Live fleet is `7/10` Hetzner servers (`web-2` & `git-data` live); `32` declared (`31` billable) Sentry crons; Better Stack heartbeats `19/20` | Recorded accurately in `D7-02` & WBS v1.0; Wave-0 adds `0` hosts and `0` Better Stack monitors |

### Key Institutional Learnings & Plan-Review Hardening Applied

- **Preflight Check 10 (`SUBST_REJECT_RE`):** `discoverability_test.command` uses zero semicolons and zero arrows, and `executor-remote-query-contract.ts` is pinned as a pure erasable-TS leaf module (no `enum`, no runtime `namespace`, no parameter properties, zero `@/` or relative runtime imports) so `/usr/bin/node` executes it directly inside the Check 10 sandbox.
- **`service-role-allowlist-gate.sh` raw grep trap:** Never write the literal tokens `createServiceClient` or `getServiceClient` anywhere inside `apps/web-platform/server/executor-remote-query-contract.ts` (including comments/TSDoc); mirror `opencode-broker-contract.ts`'s pure-leaf header wording.
- **`c4-render-argv-fixture.test.ts` bwrap literal census:** Register `scripts/opencode-exact-image-probe.mjs` in `EXPECTED_SITES` (honest registration, never obfuscation).
- **Repo containment & ESLint ratchets:** Keep both new `.test.ts` files strictly app-local (zero `../../knowledge-base` reads -> satisfies `test/repo-wide-containment.test.ts`), add JSDoc types on `.mjs` exports, use RFC 2606 / `.invalid` hostnames (`inject-host-census.test.ts`), use `os.tmpdir()` + explicit `rmSync` (`lint-trap-tempfile-ownership.py` Rules (d)+(e)), and run `npm run lint` + `test/eslint-config.test.ts` in Phase 4.
- **`#9853` State C / Q-1 alignment (`#12900`, `#7980`):** `D7-02` re-derives Q-1 from Sections 2, 15, and 16 of `2026-11-18-dpia-rescreen-egress-credential-injector.md` (including `PA-38`, `r9`, all 9 `C-1`–`C-9` gates, §9 limbs (a)+(d), and Scope Item 4) and cites code strictly by symbol name.

## Files to Create

1. `apps/web-platform/scripts/opencode-exact-image-probe.mjs` — Executable `$0.00` exact-image Docker probe runner (`--image <ref>` primary mode, optional `--markdown` output mode, fail-closed image-completeness preflight, `--security-opt seccomp=apps/web-platform/infra/seccomp-bwrap.json`, `--user 1001:1001`, `--init`, `--ulimit core=0`, `--network=none`, stripped child env, per-exec timeouts, `try/finally` + `SIGINT`/`SIGTERM` `docker rm -f` cleanup, `os.tmpdir()` + `rmSync`, `import.meta.url` CLI guard, `node:` imports, JSDoc-typed pure exports `classifyProbeResult`, `buildExactImageProbeReport`, `buildDockerExecArgs`, `renderExactImageProbeMarkdown`).
2. `apps/web-platform/test/opencode-exact-image-probe.test.ts` — Hermetic app-local Vitest suite testing probe command assembly, refusal & affirmative (`G5`) verdict classification, `expected_gap` anti-vacuity enforcement, missing-gap rejection, and `opencode.exact-image-probe.v1` schema validation (zero Docker daemon required in CI).
3. `apps/web-platform/server/executor-remote-query-contract.ts` — Pure erasable-TS leaf module defining `EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION = "executor.remote-query.v1" as const`, closed discriminated unions for `ControlToExecutorMessage` (`init`, `user_message`, `approval_decision`, `tool_rpc_result`, `ack_posture`, `jwt_refresh`, `interrupt`, `close`) and `ExecutorToControlMessage` (`sdk_message`, `approval_request`, `tool_rpc`, `telemetry`, `session_id`, `fatal`, `exit`), inbound parsers (`parseControlToExecutorMessage`, `parseExecutorToControlMessage`), outbound serializers (`serializeControlToExecutorMessage`, `serializeExecutorToControlMessage`), `toRemoteQueryInitPayload` projection, and recursive `assertNoForbiddenSecretFields` (closed-key enforcement, normalized secret-key + secret-value-prefix checks, prototype-key rejection, `WeakSet` cycle guard, `MAX_DEPTH = 32`, allowing benign `*_tokens`/`tokenUsage` telemetry keys).
4. `apps/web-platform/test/executor-remote-query-contract.test.ts` — Hermetic app-local TDD Vitest suite covering all inbound/outbound wire message variants, unknown-field rejection, secret-key & secret-value-prefix rejection (including nested array elements & separator variants), must-PASS benign telemetry (`input_tokens`, `output_tokens`, `tokenUsage`) and non-canonical messages, `jwt_refresh` opaque lease-epoch handle (zero raw JWT on the wire), `persona` required (ADR-113), `workspaceId` required (`#4767`), `approval_request`/`approval_decision` `gateKind` & `requestId` correlation, `tool_rpc`/`tool_rpc_result` correlation, and `QueryFactoryArgs` closure-stripping projection.
5. `knowledge-base/project/specs/feat-d7-9773-per-tenant-executor-wbs/evidence/d7-01-exact-image-probe-report.md` — Empirical measurement record from executing `opencode-exact-image-probe.mjs` against the verified exact production image (`$0.00`, zero live API calls), recording `HEAD` SHA, image `RepoDigest`/`BUILD_SHA`, any `Dockerfile`/`opencode-broker-*` diff since image build, kernel/`bwrap`/`opencode v2.5.1` versions, `apparmorPosture`, `yamaPtraceScope`, and all `G1`–`G7` probe outcomes + positive controls.
6. `knowledge-base/project/specs/feat-d7-9773-per-tenant-executor-wbs/evidence/d7-02-counsel-brief-and-dpia-draft.md` — Ready-to-send external French counsel brief (`#9853` State C `ePrivacy Q-1` re-derived from Sections 2, 15, and 16 of `2026-11-18-dpia-rescreen-egress-credential-injector.md` + `r9` dedicated `hel1` `cpx32` executor + Anthropic & OpenRouter hops), full Art. 35(7)(a)–(d) + Art. 35(9) + Art. 36 DPIA working draft (covering both `#11637` injector AND overdue `PA-38` Approval Queue + standalone LIA, retiring GDPR Policy §9 limb (d) and updating limb (a)), all 9 State-C gates (`C-1`–`C-9`), DPA Schedule 4 `TOM 19` + `TOM 18` + Scope Item 4 (4 paired disclosures) draft wording, and `#9852` `checkout/route.ts` `"scale"` + `#9851` `E4` + `N1` `Jikigai SARL` pre-commercial checklist.
7. `knowledge-base/project/specs/feat-d7-9773-per-tenant-executor-wbs/evidence/d7-06-s4-remote-query-split-blueprint.md` — Symbol-anchored call-site decomposition blueprint of `apps/web-platform/server/cc-dispatcher.ts` › `realSdkQueryFactory` behind `soleur-go-runner.ts` › `QueryFactory`, mapping every control-plane vs executor-side call site, all 5 `QueryFactoryArgs` closure sinks (`setDelegationContext`, `setBashAutonomous`, `setAuthScheme`, `setReplayContext`, `onResumeDropped`), `ADR-325` egress-chain boundary (`spawnEgressChain`/`disposeEgressChain`/`brokerLive`/`SandboxNetworkAccess`), `CloseQueryReason` / `CLOSE_LEASE_POLICY` ordering, approval timeout/disconnect cleanup (`PendingPromptRegistry`/`_ccPendingGates`), `#4767` cwd invariants, and `.service-role-allowlist` second-bundle import-boundary plan.

## Files to Edit

1. `apps/web-platform/test/c4-render-argv-fixture.test.ts` — Add `EXPECTED_SITES` entry for `scripts/opencode-exact-image-probe.mjs` (bwrap literal census registration; zero edits to any production code, Terraform/AppArmor files, WBS v2.5 `W01`–`W45`, or frozen Stage-3 legal files).

## Open Code-Review Overlap

None — verified against open `code-review` GitHub issues (`gh issue list --label code-review --state open --limit 200`); zero open issues touch any planned file (`c4-render-argv-fixture.test.ts` has zero open `code-review` issues).

## Implementation Phases

### Phase 1: `D7-01` Exact-Image OpenCode v2.5.1 Runtime Probe & Empirical Run (`$0.00`)

1. Write failing Vitest tests in `apps/web-platform/test/opencode-exact-image-probe.test.ts` (strictly app-local, RFC 2606 / `.invalid` hostnames only) validating `buildDockerExecArgs`, `classifyProbeResult` (both `mode: "refusal"` and `mode: "affirmative"` for `G5`; setup errors always grade `fail`, never `pass` or `expected_gap`), `buildExactImageProbeReport` (required `G1`–`G7` completeness, `schemaValid`, `allGapsAccounted`, `isolationQualified`), and `os.tmpdir()` hygiene.
2. Implement `apps/web-platform/scripts/opencode-exact-image-probe.mjs` (`node:` built-ins, argv-array `spawnSync` with zero shell interpolation, `import.meta.url` CLI guard, JSDoc-typed exports) with:
   - Primary `--image <ref>` mode + fail-closed image-completeness preflight verifying `/usr/local/bin/opencode` (`v2.5.1`), `/usr/local/bin/bwrap` shim, `/usr/bin/bwrap`, `id -u soleur-broker == 1002`, `/etc/claude-code/managed-settings.json`, and `/usr/local/share/soleur/opencode-broker-plugin.{mjs,sha256}`.
   - Production-aligned container flags (`--security-opt seccomp=apps/web-platform/infra/seccomp-bwrap.json`, `--user 1001:1001`, `--init`, `--ulimit core=0`, `--network=none`, stripped child env, per-exec timeouts, `try/finally` + `SIGINT`/`SIGTERM` `docker rm -f` cleanup).
   - Explicit host-posture capture (`kernel`, `bwrapVersion`, `opencodeVersion`, `apparmorPosture`, `yamaPtraceScope`, `imageDigest`, `buildSha`).
   - All 7 probes (`G1` `/proc/self/exe` + `opencode v2.5.1` under `--tmpfs /proc` with unfiltered `/proc` positive control; `G2` 2-tenant workspace/proc isolation; `G3` `docker exec -u 1002:1002` `soleur-broker` UDS `0710`/`0660` + honest `expected_gap` on missing `SO_PEERCRED` in sidecar; `G4` `--unshare-net` vs in-container `127.0.0.1` loopback positive control; `G5` real `opencode v2.5.1` `opencode.json` schema & plugin-hook affirmative probe; `G6` both raw `/usr/bin/bwrap` and shim `/usr/local/bin/bwrap` nested-userns `Operation not permitted` check; `G7` `ptrace`/`process_vm_readv` with Yama-aware parent↔child positive control + `roots.dataDir` write check).
   - Exit-code contract: `0` when `schemaValid && allGapsAccounted && unexpectedFails === 0` (even when `isolationQualified === false` due to honest `expected_gap`s); non-zero on any harness/preflight/positive-control/unexpected failure.
3. Register `scripts/opencode-exact-image-probe.mjs` in `apps/web-platform/test/c4-render-argv-fixture.test.ts` (`EXPECTED_SITES`).
4. Run `node apps/web-platform/scripts/opencode-exact-image-probe.mjs --image ghcr.io/jikig-ai/soleur-web-platform:v0.478.7` locally (`$0.00`, `--network=none`) and record the exact empirical output + any `Dockerfile`/`opencode-broker-*` diff since `v0.478.7` in `knowledge-base/project/specs/feat-d7-9773-per-tenant-executor-wbs/evidence/d7-01-exact-image-probe-report.md` (noting the intentional WBS `.mts` -> `.mjs`+`.test.ts` path split).

### Phase 2: `D7-06` `RemoteQuery` Wire Contract & Split Blueprint (TDD First)

1. Write failing app-local Vitest tests in `apps/web-platform/test/executor-remote-query-contract.test.ts` covering:
   - All 8 `ControlToExecutorMessage` variants (`init`, `user_message`, `approval_decision`, `tool_rpc_result`, `ack_posture`, `jwt_refresh`, `interrupt`, `close`) and all 7 `ExecutorToControlMessage` variants (`sdk_message`, `approval_request`, `tool_rpc`, `telemetry`, `session_id`, `fatal`, `exit`).
   - Required `persona: "command_center" | "support"` (ADR-113) and `workspaceId` (`#4767`) on `init`; `requestId` + `gateKind` (`"review_gate" | "disclosure" | "cost_cap" | "credential_vend"`) + `deadlineMs` + closed `decision` (`"allow" | "deny" | "timeout" | "cancelled"`) on approvals; `requestId` correlation on `tool_rpc` ↔ `tool_rpc_result`; opaque non-secret `leaseEpoch`/`refreshNonce`/`expiresAt`/`revoked` on `jwt_refresh` (zero raw JWT/secret token on the wire); `turnId`/`seq` on `user_message`/`interrupt`; closed `CloseQueryReason` + `graceMs` on `close`.
   - Closed-key rejection of unknown extra fields, prototype-key rejection (`__proto__`, `constructor`, `prototype`), recursion depth cap (`MAX_DEPTH = 32`) & cycle check, normalized secret-key & secret-value-prefix rejection (`OPENROUTER_API_KEY`, `ANTHROPIC_API_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, `OPENCODE_BROKER_ENCRYPTION_KEY`, `BYOK_ENCRYPTION_KEY`, `CLAUDE_CODE_OAUTH_TOKEN`, `SENTRY_USERID_PEPPER`, `GH_TOKEN`, `apiKey`, `accessToken`, `authorization`, `privateKey`, `sk-or-v1-`, `sk-ant-`, `ghp_`, `ghs_`, `github_pat_`, `sbp_`, `dp.st.`, `-----BEGIN .*PRIVATE KEY-----`) across both inbound parsers and outbound serializers, plus **must-PASS** rows for benign telemetry (`input_tokens`, `output_tokens`, `tokenUsage`) and non-canonical messages.
   - `toRemoteQueryInitPayload()` stripping non-serializable `QueryFactoryArgs` closures and env maps.
2. Implement `apps/web-platform/server/executor-remote-query-contract.ts` as a pure erasable-TS leaf module (named exports only, zero `any`, `unknown` boundary guards, `Object.freeze([... ] as const)`, exhaustive `never` switches, zero `@/` or relative runtime imports, zero Supabase/Sentry/encryption imports, and zero literal mentions of `createServiceClient` or `getServiceClient` even in comments/TSDoc).
3. Inspect `apps/web-platform/server/cc-dispatcher.ts` › `realSdkQueryFactory` and `apps/web-platform/server/soleur-go-runner.ts` › `QueryFactory` / `QueryFactoryArgs` / `CloseQueryReason` and author `knowledge-base/project/specs/feat-d7-9773-per-tenant-executor-wbs/evidence/d7-06-s4-remote-query-split-blueprint.md` mapping every control-plane vs executor-side call site, all 5 closure sinks, `ADR-325` egress-chain custody (`spawnEgressChain`/`disposeEgressChain`/`brokerLive`/`SandboxNetworkAccess`), approval timeout/disconnect cleanup, `CloseQueryReason` / `CLOSE_LEASE_POLICY`, `#4767` invariants, and `.service-role-allowlist` second-bundle import-boundary plan (incorporating Phase 1 `D7-01` findings).

### Phase 3: `D7-02` External French Counsel Brief (`ePrivacy Q-1`) & Full Art. 35(7) DPIA Draft Pack

1. Read `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md` (Sections 2, 5, 6, 7(C), 11, 13, 15, 16), `knowledge-base/legal/data-processing-agreement-template.md`, `docs/legal/gdpr-policy.md` (§9), and `apps/web-platform/app/api/checkout/route.ts` to ground every claim by symbol name (never line number) and derive Q-1 1:1 from its own data-flow table (`#12900`).
2. Author `knowledge-base/project/specs/feat-d7-9773-per-tenant-executor-wbs/evidence/d7-02-counsel-brief-and-dpia-draft.md` containing:
   - Re-derived `#9853` State C external French counsel brief (`ePrivacy Art. 5(1)` / `CPCE` / `Code pénal art. 226-15` Q-1 incorporating per-session hook placement, hook key custody, `list-live` approval rows, expanded B-4/Sentry fields, Section 15 item 14 mirror-0 + dispatcher GitHub write tools, `r9` dedicated `hel1` `cpx32` executor host, Anthropic `ANTHROPIC_BASE_URL` hop, and OpenRouter `soleur-opencode-broker` `UID 1002`).
   - Full Art. 35(7)(a)–(d) + Art. 35(9) + Art. 36 DPIA working draft covering both `#11637` injector + hosted OpenCode/Claude repo-local Bash AND overdue `PA-38` (Approval Queue) + standalone LIA, retiring GDPR Policy §9 limb (d) and updating limb (a).
   - Mapping of all 9 State-C gates (`C-1`–`C-9`), DPA Schedule 4 **TOM 19** (new category, measured gVisor boundary + honest residuals) & **TOM 18** + `#9853` Scope Item 4 (all 4 paired disclosures) + owed `Superseded` markers (`t3_rescreen`, `TOM 18(v)`).
   - `#9852` `checkout/route.ts` `"scale"` audit + `#9851` `E4` + `N1` `Jikigai SARL` pre-commercial readiness checklist + Phase 1 `D7-01` empirical summary.
3. Verify zero diff on all frozen Stage-3 legal files (`terms-and-conditions.md`, `sub-processors.md`, `article-30*-register.md`, `customer-dpa-register.md`, `TC_VERSION = "2.6.2"`, `compliance-posture.md` Vendor DPA Status cols 1–5) and `opencode-stage3-wbs-v2.5.md`.

### Phase 4: Verification, Lint & Ratchet Gates

1. Run Vitest on `apps/web-platform/test/executor-remote-query-contract.test.ts`, `apps/web-platform/test/opencode-exact-image-probe.test.ts`, `apps/web-platform/test/c4-render-argv-fixture.test.ts`, `apps/web-platform/test/eslint-config.test.ts`, `apps/web-platform/test/repo-wide-containment.test.ts`, `apps/web-platform/test/docker-context-import-containment.test.ts`, and `apps/web-platform/test/credential-broker/inject-host-census.test.ts`, plus `npx tsc --noEmit` and `npm run lint` in `apps/web-platform`.
2. Run repo hygiene & contract gates from worktree root:
   - `node apps/web-platform/scripts/lint-fixture-content.mjs <all-changed-files>`
   - `python3 scripts/lint-trap-tempfile-ownership.py --check-highwater`
   - `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-26-feat-d7-9773-wave0-zero-spend-probes-and-blueprints-plan.md`
   - `bash apps/web-platform/scripts/service-role-allowlist-gate.sh`
   - `bash scripts/lint-legal-registers.sh`
   - `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh knowledge-base/project/specs/feat-d7-9773-per-tenant-executor-wbs/decision-challenges.md`
   - The `## Observability` `discoverability_test.command` under `/usr/bin/node`
   - `git diff --name-only $(git merge-base origin/main HEAD)..HEAD` frozen-file audit.

## Observability

Wave-0 adds one dark pure-leaf TypeScript wire-contract library (`apps/web-platform/server/executor-remote-query-contract.ts`, unwired to runtime dispatch) and one local/CI exact-image probe CLI (`apps/web-platform/scripts/opencode-exact-image-probe.mjs`), with zero new live daemons, zero runtime routes, and zero Better Stack or Sentry monitor additions.

```yaml
liveness_signal:
  what: "Wave-0 exact-image probe JSON verdict (opencode.exact-image-probe.v1) + CI Vitest execution of executor-remote-query-contract.test.ts and opencode-exact-image-probe.test.ts"
  cadence: "per-PR CI run and on-demand local exact-image probe invocation"
  alert_target: "PR CI required check status on GitHub (zero live Better Stack or Sentry monitors added in Wave 0)"
  configured_in: "apps/web-platform/test/opencode-exact-image-probe.test.ts and apps/web-platform/test/executor-remote-query-contract.test.ts"

error_reporting:
  destination: "Vitest / Node CLI stdout+stderr structured JSON error diagnostics (dark unwired module; no live Sentry runtime calls until Wave-1 D7-09/D7-12 wires it with reportSilentFallback)"
  fail_loud: "parse/serialize helpers return typed { ok: false, code, message } errors and assertNoForbiddenSecretFields rejects secret-bearing payloads; opencode-exact-image-probe.mjs exits non-zero on preflight, positive-control, missing-gap, or unexpected harness failure"

failure_modes:
  - mode: "Secret key field or secret value prefix accidentally introduced into RemoteQuery wire payload (inbound or outbound)"
    detection: "Unit/contract layer: assertNoForbiddenSecretFields fails closed in both parse and serialize chokepoints of executor-remote-query-contract.ts, verified by executor-remote-query-contract.test.ts"
    alert_route: "CI required test check failure blocking PR merge"
  - mode: "Exact-image probe produces vacuous PASS or false expected_gap because a probe errored out at setup rather than proving kernel/bwrap behavior"
    detection: "In-probe anti-vacuity layer: classifyProbeResult requires both exact refusal/affirmative signature and passing positive control in opencode-exact-image-probe.mjs"
    alert_route: "Non-zero exit code + structured JSON failure line in probe stdout and CI failure in opencode-exact-image-probe.test.ts"
  - mode: "Wave-0 accidentally mutates frozen Stage-3 legal files or WBS v2.5"
    detection: "Static diff layer: git diff merge-base check + CI legal mirror/SHA parity gates"
    alert_route: "CI required check failure blocking PR merge"

logs:
  where: "CI job stdout (JSON probe output) and committed empirical evidence record knowledge-base/project/specs/feat-d7-9773-per-tenant-executor-wbs/evidence/d7-01-exact-image-probe-report.md"
  retention: "GitHub Actions 90-day run logs + permanent git history for evidence report"

discoverability_test:
  command: "node --input-type=module -e 'console.log((await import(\"./apps/web-platform/server/executor-remote-query-contract.ts\")).EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION)'"
  expected_output: "executor.remote-query.v1"
```

## Guard Contract

### Guard 1 — `RemoteQuery` Secret-Free Wire Boundary (`assertNoForbiddenSecretFields`)

**Property.** No `ControlToExecutorMessage` or `ExecutorToControlMessage` accepted by inbound parsing or emitted by outbound serialization may contain an unknown envelope key, a prototype-pollution key, a forbidden credential/master-key field name (normalized across case and `-`/`_` separators), or a high-confidence secret value prefix at any nesting depth (up to `MAX_DEPTH = 32`).

**Assembly.** Four chokepoints in `apps/web-platform/server/executor-remote-query-contract.ts`: inbound `parseControlToExecutorMessage()` and `parseExecutorToControlMessage()`, outbound `serializeControlToExecutorMessage()` and `serializeExecutorToControlMessage()`, plus `toRemoteQueryInitPayload()` stripping non-serializable `QueryFactoryArgs` closures — all enforcing closed-key validation and invoking `assertNoForbiddenSecretFields()` recursively with cycle detection and `MAX_DEPTH = 32`.

**Anchor.** `apps/web-platform/vitest.config.ts` (`unit` project `include: ["test/**/*.test.ts"]`) executing `apps/web-platform/test/executor-remote-query-contract.test.ts` on every PR CI check, plus `apps/web-platform/test/repo-wide-containment.test.ts`.

**Mutation matrix.**

| # | Mutation / Test Case | Expected Verdict | What It Proves |
|---|---|---|---|
| 1 | Inject `OPENROUTER_API_KEY`, `ANTHROPIC_API_KEY`, or `x-api-key` at top level of `init`, OR embed `Bearer sk-or-v1-abc123` under benign key `note` in outbound `serializeControlToExecutorMessage()` | **RED** (`forbidden_secret_field` / `forbidden_secret_value`) | Both key-name and value-prefix rejection hold across inbound AND outbound chokepoints |
| 2 | Inject `OPENCODE_BROKER_ENCRYPTION_KEY` nested inside a second array element (`items[1].meta.broker_encryption_key`) after a compliant first element, or pass an unknown extra envelope key `extraField: 1` | **RED** (`forbidden_secret_field` / `unknown_field`) | Recursive traversal does not stop at first compliant element and closed-key check rejects extra fields |
| 3 | Comment out `assertNoForbiddenSecretFields` inside `parseControlToExecutorMessage` or `serializeControlToExecutorMessage` (dispatch mutation) | **RED** (contract suite fails) | Guard dispatch is actually invoked on both inbound and outbound paths |
| 4 | Pass a valid non-canonical `telemetry` message containing `{ input_tokens: 120, output_tokens: 45, tokenUsage: { total: 165 } }` and a valid `jwt_refresh` with opaque `leaseEpoch` | **PASS** (`ok: true`) | Must-PASS non-canonical input proves telemetry `*_tokens` keys and opaque `jwt_refresh` are not false-positived |
| 5 | Mutate the test helper in `executor-remote-query-contract.test.ts` to skip asserting `result.ok === false` (harness mutation) | **RED** (assertion count / negative control fails) | Suite itself cannot pass vacuously on a broken assertion helper |

### Guard 2 — Exact-Image Probe Anti-Vacuity Classifier (`classifyProbeResult`)

**Property.** No `G1`–`G7` probe in `opencode-exact-image-probe.mjs` may be graded `pass` OR `expected_gap` unless its paired positive control succeeded AND its exact expected refusal/affirmative/gap-reproduction signature matched (setup errors and failed positive controls must always grade `fail`).

**Assembly.** Single classification chokepoint `classifyProbeResult()` (supporting `mode: "refusal"` and `mode: "affirmative"` for `G5`) and report aggregator `buildExactImageProbeReport()` in `apps/web-platform/scripts/opencode-exact-image-probe.mjs`, covering every entry in `REQUIRED_GAP_IDS = ["G1", "G2", "G3", "G4", "G5", "G6", "G7"]`, paired with fail-closed image-completeness preflight before any probe runs.

**Anchor.** `apps/web-platform/vitest.config.ts` (`unit` project) executing `apps/web-platform/test/opencode-exact-image-probe.test.ts` in CI without needing a live Docker daemon.

**Mutation matrix.**

| # | Mutation / Test Case | Expected Verdict | What It Proves |
|---|---|---|---|
| 1 | Feed `G6` probe with `exitCode: 1`, `stderr: "bwrap: execvp failed: No such file or directory"` (setup error, missing `Operation not permitted`) | **RED** (`status: "fail"`, reason `missing_refusal_signature`) | Bare `rc != 0` cannot pass vacuously |
| 2 | Feed `G7` probe declared as `expected_gap` with `positiveControlPassed: false` or setup `ENOENT` error | **RED** (`status: "fail"`, reason `positive_control_failed` / `setup_error`) | Broken probe cannot hide behind `expected_gap` |
| 3 | Omit `G7` after compliant `G1`–`G6` entries in `buildExactImageProbeReport()` | **RED** (`report.allGapsAccounted === false`, `missingGaps: ["G7"]`) | Aggregator checks all 7 required gap IDs, not only the first |
| 4 | Supply a compliant non-canonical report where `G1`/`G2`/`G4`/`G6` are `pass`, `G5` is affirmative `pass`/`expected_gap`, and `G3`/`G7` are honest `expected_gap` with passing positive controls | **PASS** (`report.schemaValid === true`, `report.allGapsAccounted === true`, `report.unexpectedFails === 0`, `report.isolationQualified === false`) | Must-PASS non-canonical input proves honest gap recording succeeds while refusing premature qualification |
| 5 | Remove `positiveControlPassed` check in `classifyProbeResult` (dispatch mutation) | **RED** (unit test row 2 fails immediately) | Anti-vacuity guard is pinned by tests |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief/selection] Proceed to planning — run soleur:plan to plan Wave-0 (D7-01 exact-image probe, D7-02 counsel/DPIA brief, D7-06 S4 RemoteQuery blueprint)" | Phases 1, 2, 3, 4; Files to Create 1–7 | mapped |
| 2 | "[brief] Keep FLAG_OPENCODE_OPENROUTER_BYOK=0, FLAG_OPENCODE_ENGINE=0, #14417 unenrolled, OPENCODE_PRODUCTION_ROUTE_ROWS opencode-openrouter-byok UNVERIFIED, D10 3-lane guardrails armed, and frozen legal files untouched" | Phase 3 step 3; AC6 diff-scoped check | mapped |
| 3 | "[brief] Preserve WBS v2.5 zero-summing rule, 45-package conservation (W01–W45), and hard UNESTIMATED locks on W29, W45, and D7 (#9773)" | Standalone WBS v1.0 (`D7-01`–`D7-16`), zero edits to `opencode-stage3-wbs-v2.5.md`, AC6 | mapped |
| 4 | "[operator D3/D4] Approach B: Front-Loaded Parallel Spike & Counsel Track; Stage 0 starts strictly at $0.00" | `D7-01`, `D7-02`, `D7-06` all `$0.00`; `D7-02b` counsel fee & `D7-03` canary VM queued as explicit operator gates outside this PR | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/scripts/opencode-exact-image-probe.mjs` + `test/opencode-exact-image-probe.test.ts` + `evidence/d7-01-exact-image-probe-report.md` | "D7-01 exact-image probe" (ask 1) | asked |
| `knowledge-base/project/specs/feat-d7-9773-per-tenant-executor-wbs/evidence/d7-02-counsel-brief-and-dpia-draft.md` | "D7-02 counsel/DPIA brief" (ask 1) | asked |
| `apps/web-platform/server/executor-remote-query-contract.ts` + `test/executor-remote-query-contract.test.ts` + `evidence/d7-06-s4-remote-query-split-blueprint.md` | "D7-06 S4 RemoteQuery blueprint" (ask 1) | asked |
| `apps/web-platform/test/c4-render-argv-fixture.test.ts` (`EXPECTED_SITES` entry) | — | inferred — justification: required by CI bwrap literal census (`test/c4-render-argv-fixture.test.ts`) whenever a new script under `apps/web-platform/scripts/` invokes `bwrap` |
| `## Guard Contract` + `## Observability` + Phase 4 ratchet verification | — | inferred — justification: mandatory repo enforcement contracts (`plan` Phases 2.9 & 2.12, `lint-guard-contract.py`, `lint-trap-tempfile-ownership.py`, `lint-fixture-content.mjs`, ESLint baseline ratchet) |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `knowledge-base`
- Planned files: 8 (7 created, 1 test-census edit) | Estimated changed lines: ~760
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR (Draft PR `#14727` with clean per-package commits for `D7-01`, `D7-06`, and `D7-02`)

## Acceptance Criteria

- [ ] **AC1 (`D7-01` Exact-Image Probe & Anti-Vacuity Suite):** `apps/web-platform/scripts/opencode-exact-image-probe.mjs` and app-local `apps/web-platform/test/opencode-exact-image-probe.test.ts` pass all unit and mutation rows (Guard 2, covering both refusal and affirmative `G5` probes, `expected_gap` anti-vacuity, and `G1`–`G7` completeness), register cleanly in `apps/web-platform/test/c4-render-argv-fixture.test.ts`, and satisfy `lint-trap-tempfile-ownership.py` (`os.tmpdir()` + `rmSync`).
- [ ] **AC2 (`D7-01` Empirical Measurement Report at `$0.00`):** `opencode-exact-image-probe.mjs --image ghcr.io/jikig-ai/soleur-web-platform:v0.478.7` executes locally at `$0.00` under `--network=none` + `seccomp-bwrap.json`, and `knowledge-base/project/specs/feat-d7-9773-per-tenant-executor-wbs/evidence/d7-01-exact-image-probe-report.md` records the exact `HEAD` SHA, image `RepoDigest`/`BUILD_SHA`, any `Dockerfile`/`opencode-broker-*` diff since `v0.478.7`, host posture (`apparmorPosture`, `yamaPtraceScope`, `kernel`, `bwrapVersion`, `opencodeVersion`), and validated `opencode.exact-image-probe.v1` `G1`–`G7` results (`schemaValid === true && allGapsAccounted === true`).
- [ ] **AC3 (`D7-06` Wire Contract):** `apps/web-platform/server/executor-remote-query-contract.ts` is a pure erasable-TS leaf module exporting `EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION`, all 8 `ControlToExecutorMessage` (incl. `tool_rpc_result` and opaque `jwt_refresh`) + 7 `ExecutorToControlMessage` discriminated unions, inbound parsers, outbound serializers, `toRemoteQueryInitPayload()`, and Guard 1 (`assertNoForbiddenSecretFields` covering key names + secret value prefixes + benign `*_tokens` must-PASS), passing `apps/web-platform/test/executor-remote-query-contract.test.ts`, `service-role-allowlist-gate.sh`, and the Check 10 `discoverability_test.command`.
- [ ] **AC4 (`D7-06` Split Blueprint):** `knowledge-base/project/specs/feat-d7-9773-per-tenant-executor-wbs/evidence/d7-06-s4-remote-query-split-blueprint.md` maps every control-plane vs executor-side boundary of `apps/web-platform/server/cc-dispatcher.ts` › `realSdkQueryFactory` behind `soleur-go-runner.ts` › `QueryFactory`, including all 5 closure sinks, `ADR-325` egress-chain custody, approval timeout/disconnect cleanup, `CloseQueryReason` / `CLOSE_LEASE_POLICY`, `#4767` cwd invariants, and `.service-role-allowlist` second-bundle import-boundary plan.
- [ ] **AC5 (`D7-02` Counsel Brief & DPIA Draft Pack):** `knowledge-base/project/specs/feat-d7-9773-per-tenant-executor-wbs/evidence/d7-02-counsel-brief-and-dpia-draft.md` contains the re-derived `#9853` State C external French counsel brief (`ePrivacy Q-1` aligned 1:1 with its data-flow table, Sections 2/15/16 + `r9` + Anthropic/OpenRouter hops), full Art. 35(7)(a)–(d) + Art. 35(9) + Art. 36 DPIA draft (incl. overdue `PA-38` + standalone LIA + §9 limbs (a)+(d)), all 9 State-C gates (`C-1`–`C-9`), DPA Schedule 4 `TOM 19` + `TOM 18` + Scope Item 4 draft wording, and `#9852`/`#9851`/`N1` checklist, citing code strictly by symbol name.
- [ ] **AC6 (Branch-Diff Guardrails & Ratchets):** Verified strictly on `git diff --name-only $(git merge-base origin/main HEAD)..HEAD`: zero edits to `opencode-stage3-wbs-v2.5.md`, `docs/legal/*`, `knowledge-base/legal/*-register.md`, `TC_VERSION`, `compliance-posture.md`, `apparmor-soleur-bwrap.profile`, `apps/web-platform/.env.example`, or `apps/web-platform/lib/feature-flags/server.ts`; `$0.00` incremental spend; all Phase 4 Vitest suites, `tsc --noEmit`, `npm run lint`, `apps/web-platform/scripts/lint-fixture-content.mjs`, `scripts/lint-trap-tempfile-ownership.py --check-highwater`, `scripts/lint-guard-contract.py`, `apps/web-platform/scripts/service-role-allowlist-gate.sh`, `scripts/lint-legal-registers.sh`, and `plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh` pass.

## Domain Review

**Domains relevant:** Engineering, Finance, Product, Legal, Operations *(carried forward from `2026-12-26` brainstorm `## Domain Assessments`)*

**Brainstorm-recommended specialists:** None (UI tier is NONE; external French counsel is a founder-gated external retention in `D7-02b`, not a plugin specialist).

### Engineering

**Status:** reviewed (brainstorm carry-forward + Plan Review `2026-12-26`)
**Assessment:** Verified `buildOpencodeBwrapArgs()` unwired at runtime, `soleur-opencode-broker` unprovisioned with missing `SO_PEERCRED`, `realSdkQueryFactory` at ~4,367 lines, and `ADR-325` Arm D non-discharge. Endorsed `$0.00` `D7-01` exact-image probe first (against cached `v0.478.7` with completeness preflight & posture disclosure), runtime-neutral contract, and spike-gated `UNESTIMATED` Wave-1 locks.

### Finance

**Status:** reviewed (brainstorm carry-forward, `2026-12-26`)
**Assessment:** Recomputed live `expenses.md` baseline (`~$404.72`–`$424/mo` actual COGS once `web-2`/`git-data`/Soleur Workers Paid drift is reconciled) and vendor cliffs. Mandated `$0.00` Wave-0 spend, disjoint `D7-*` namespace, zero-summing, 3-bucket cost separation, and Kill-Switches `K1`–`K4`.

### Legal

**Status:** reviewed (brainstorm carry-forward, `2026-12-26`)
**Assessment:** Mandated zero diff on frozen Stage-3 legal files until `W32`, external French counsel ePrivacy Q-1 + full Art. 35(7) DPIA under `#9853` State C (incl. `PA-38` and §9 limbs (a)+(d)), DPA Schedule 4 `TOM 19`, symbol-only code citations, and `soleur:gdpr-gate` on regulated-data / `single-user incident` PRs.

### Operations

**Status:** reviewed (brainstorm carry-forward, `2026-12-26`)
**Assessment:** Confirmed `7/10` live Hetzner servers, `hel1-dc2` `cpx32` stock stability, Better Stack cliffs (`10/10` uptime, `19/20` heartbeats), and Sentry cron headroom (`~$50.82/mo`). Wave-0 touches zero live hosts or monitors.

### Product

**Status:** reviewed (brainstorm carry-forward, `2026-12-26`; Product/UX Gate tier: `NONE` — zero UI files created or edited)
**Assessment:** Confirmed `single-user incident` threshold and aligned Wave-0 deliverables with the operator's locked unified Stage-1 + networked Bash + Approach B scope.

## Test Scenarios

1. **Probe anti-vacuity & completeness (`opencode-exact-image-probe.test.ts`):** Setup error (`rc=1` without refusal signature) fails; `expected_gap` without passing positive control fails; missing any of `G1`–`G7` fails; affirmative `G5` check works; honest `expected_gap` on `G3`/`G7` passes schema/accounting while setting `isolationQualified: false`.
2. **Live exact-image probe (`D7-01`):** `node apps/web-platform/scripts/opencode-exact-image-probe.mjs --image ghcr.io/jikig-ai/soleur-web-platform:v0.478.7` runs under `--network=none` + `seccomp-bwrap.json` at `$0.00` and records live `G1`–`G7` findings.
3. **Contract positive, negative & secret-guard tests (`executor-remote-query-contract.test.ts`):** All 8 inbound + 7 outbound message variants parse and serialize cleanly; unknown fields, missing `persona`/`workspaceId`, prototype keys, depth > 32, forbidden secret keys/value prefixes (inbound & outbound) fail closed; benign `input_tokens`/`output_tokens`/`tokenUsage` and opaque `jwt_refresh` pass; `toRemoteQueryInitPayload()` strips closure callbacks.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6 — verified complete above (`single-user incident`).
- `apps/web-platform/server/executor-remote-query-contract.ts` must stay a pure erasable-TS leaf module (unwired to production dispatch, zero `@/`/relative runtime imports, zero literal `createServiceClient`/`getServiceClient` mentions even in TSDoc/comments) so `/usr/bin/node` runs `discoverability_test.command` cleanly and `service-role-allowlist-gate.sh` passes.
- `opencode-exact-image-probe.mjs` runs strictly with `--network=none` and stripped child env (`#14491` D10 Lanes A & B: `$0.00` spend, zero outbound OpenRouter/Anthropic/Mistral calls) and explicitly records `apparmorPosture` + `yamaPtraceScope` so a local Linux host without AppArmor never masquerades as production `web-1` parity.
- `d7-02-counsel-brief-and-dpia-draft.md` lives strictly under `knowledge-base/project/specs/feat-d7-9773-per-tenant-executor-wbs/evidence/` (NOT `knowledge-base/legal/audits/` — preserves Stage-3 `W32` legal freeze and avoids `lint-legal-registers.sh` Art. 33 waiver triggers).
