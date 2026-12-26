---
title: "D7 (#9773) Per-Tenant Executor Topology — Unified Stage 0 + Stage 1 Specification"
status: draft
owner: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
issues: [9773, 9842]
related_epic: 14404
brainstorm: knowledge-base/project/brainstorms/2026-12-26-d7-9773-per-tenant-executor-wbs-brainstorm.md
wbs: knowledge-base/engineering/operations/references/d7-9773-per-tenant-executor-wbs-v1.0.md
branch: feat-d7-9773-per-tenant-executor-wbs
pr: 14727
created: 2026-12-26
updated: 2026-12-26
---

# Feature: D7 (`#9773`) Per-Tenant Executor Topology (Unified Stage 0 + Stage 1)

## Problem Statement

On `2026-12-23`, founder decision `G7` required Phase-1 repo-local Bash execution for Segment B design partners on hosted OpenCode (`#14404`), upgrading `D7` (`#9773`) from conditional to a triggered hard prerequisite blocking Stage-3 PR D customer-BYOK enablement (`knowledge-base/engineering/operations/references/opencode-stage3-wbs-v2.5.md`).

At `HEAD` (`a225717426`), neither hosted engine satisfies a `single-user incident` multi-tenant isolation boundary under arbitrary repo-local Bash:

1. **OpenCode (`ADR-349`):** `buildOpencodeBwrapArgs()` (`apps/web-platform/server/opencode-launcher.ts`) is unwired at runtime (`createOpencodeRuntimeLauncher()` spawns `/usr/local/bin/opencode` v2.5.1 directly); `soleur-opencode-broker` (`UID 1002`) has zero infrastructure provisioning and no `SO_PEERCRED` check; `infra/seccomp-bwrap.json` and `infra/apparmor-soleur-bwrap.profile` do not deny `ptrace`/`process_vm_readv`; and `roots.dataDir` (`opencode.db`) is mounted read-write alongside Bash in the same namespace.
2. **Claude Code (`#9842` / `ADR-075` / `ADR-325`):** `realSdkQueryFactory` (~4,367 lines in `apps/web-platform/server/cc-dispatcher.ts`) runs the Agent SDK `query()` loop, BYOK leases, in-process MCP servers, `canUseTool`, and hooks inside the shared `soleur-web-platform` Node process (`UID 1001`), while `#11637` (`iron-proxy v0.56.0`) runs as `UID 1001` dark-launched (`FLAG_CREDENTIAL_BROKER=0`) for GitHub hosts only (no Anthropic API-key hop yet).
3. **Managed fallback (`#9859` Arm D / PR `#14703`, `2026-12-25`):** Cloudflare Sandbox did not discharge `ADR-325` Decision 3 (`hasNameConstraints: false`, US entrypoint `ATL`, unmeasured writes/streaming/billing, open CLO gates), so Hetzner EU (`hel1`) self-hosted execution remains primary.

## Goals

- Deliver a **unified Stage 0 + Stage 1 per-tenant executor** covering **both OpenCode and Claude Code** (`#9773` + `#9842` Stages 0–1) before `#14404` Stage-3 PR D customer-BYOK enablement, closing `#9851`'s Art. 32 shared-heap/procfs/network residual across both engines with zero split posture in DPA Schedule 4 TOM 19.
- Support **networked / credentialed repo-local Bash** (`git push`, `gh`, HTTPS package installs) in Stage 1 via `#11637` (`ADR-325` Decision 1 re-measured inside the executor runtime) plus out-of-sandbox inference brokers for both OpenRouter (`soleur-opencode-broker`) and Anthropic keys, gated on `#13946` and external French counsel ePrivacy Q-1 (`#9853` State C).
- Execute **Approach B (Front-Loaded Parallel Spike & Counsel Track)**: start strictly at `$0.00` (`D7-01` exact-image OpenCode v2.5.1 runtime probe + brief prep), then immediately queue explicit operator approval gates for external French counsel (`#9853` ePrivacy Q-1 + full Art. 35(7) DPIA) and the `S1a` Hetzner Cloud gVisor canary VM to run in parallel with `S0`/`S2`/`S3`/`S4`/`S5`.
- Target **1 dedicated Hetzner EU (`hel1`) `cpx32` cattle executor host** (`ubuntu-26.04`, 4c/8g, LUKS-encrypted volume, `~$39.58/mo`, separate spend approval before apply), avoiding `web-1` pet host coupling (`ubuntu-24.04`, SSH `apparmor_bwrap_profile` `triggers_replace`) and preserving DPD §4.2 `hel1` locality.
- Maintain a standalone, CFO/CTO-governed bottom-up WBS (`knowledge-base/engineering/operations/references/d7-9773-per-tenant-executor-wbs-v1.0.md`, `D7-01`–`D7-16`) that strictly preserves WBS v2.5 45-package conservation (`W01`–`W45`), zero-summing, spike-gated `UNESTIMATED` locks, and CFO Kill-Switches `K1`–`K4`.

## Non-Goals

- **No `#9842` Stage 2 (cron/eval fleet migration, ADR-243 reconciliation, multi-node executor auto-scaling pool) or Stage 3 (legacy `agent-runner.ts` tool triage, ADR-068 Phase 3 GA multi-host placement):** Explicitly decoupled from `#14404` PR D; tracked separately under `#9842`.
- **No upfront bare-metal KVM / Kata (`S1b`/`S11` Robot `AX42`, `~$105.08/mo + ~$52.92` setup) or managed Cloudflare Sandbox spend:** `S1b`/`S11` is gated strictly behind CFO Kill-Switch `K1` (only if `S1a` gVisor fails its pre-committed file-I/O canary); Cloudflare Sandbox stays non-primary until `ADR-325` Decision 3 + Decision 4 + CLO gates are independently discharged.
- **No modifications to Stage-3 PR D frozen legal files or WBS v2.5 during `#9773` dark work:** `terms-and-conditions.md`, `sub-processors.md`, `article-30*-register.md`, `customer-dpa-register.md`, `TC_VERSION = "2.6.2"`, `compliance-posture.md` Vendor DPA Status cols 1–5, and `opencode-stage3-wbs-v2.5.md` remain at zero diff until Stage-3 `W32` (post-`2027-01-10` `#14416`).
- **No live customer traffic, test spend, or flag flips in this scoping PR:** `FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, `FLAG_CREDENTIAL_BROKER=0`, `opencode-openrouter-byok` `UNVERIFIED`, and `#14417` unenrolled stay unchanged.
- **No new UI surfaces:** `W31` dark UI (`PR #14629`) carries zero isolation over-claims and requires no UI changes for `#9773` scoping (Phase 3.55 visual design does not apply).

## Functional Requirements

### FR1: Whole-Loop Per-Tenant Sandboxed Execution (OpenCode + Claude Code)

Each tenant session for both OpenCode (`opencode run --standalone --format json`) and Claude Code (`RemoteQuery` replacing in-process `realSdkQueryFactory`) executes its complete agent loop, tool execution (including repo-local Bash), and hooks inside a dedicated per-session gVisor (`runsc`, systrap) sandbox (or verified `#9859` `S0` winner) launched by a host-side executor supervisor. No two tenants ever share an application heap, PID namespace, mount namespace, network namespace, or `/proc` view.

### FR2: Out-of-Sandbox Credential Custody (OpenRouter, Anthropic, GitHub)

Tenant secrets (`OPENROUTER_API_KEY`, `ANTHROPIC_API_KEY`, GitHub App installation tokens) and control-plane master keys (`OPENCODE_BROKER_ENCRYPTION_KEY`, `SUPABASE_SERVICE_ROLE_KEY`) never enter the sandbox process environment, command line, or tenant-readable filesystem. OpenCode inference traverses `soleur-opencode-broker` (`UID 1002` + `SO_PEERCRED` + single-attempt 256-bit `capabilityToken`); Claude inference traverses the Anthropic-key egress hop (`S3` `#9845`); and credentialed `git push`/`gh`/HTTPS Bash operations traverse the `#11637` ADR-325 approval-gated egress hop re-measured under the new runtime.

### FR3: Provider-Neutral Executor Host Contract & Dedicated `hel1` `cpx32` Node

The executor host conforms to a provider-neutral Linux contract (`cgroup v2`, systemd, digest-pinned `runsc` past CVE-2026-96812, private-net `10.0.1.0/24` + IMDS `169.254.169.254` deny, ADR-161 transient per-session cgroup scopes with `memory.max` & `pids.max`, unconditional reap on parent death) provisioned via immutable Terraform on a dedicated Hetzner EU (`hel1`) `cpx32` (`ubuntu-26.04`) cattle host with a LUKS-encrypted workspace volume.

### FR4: Claude `RemoteQuery` & Approval/MCP Remoting

`realSdkQueryFactory` (`apps/web-platform/server/cc-dispatcher.ts`) splits into control-plane preparation and an executor-hosted `RemoteQuery` implementing the SDK `Query` interface behind `soleur-go-runner.ts` › `QueryFactory`, remoting `canUseTool` / review-gate approvals, `jwt_refresh`, and privileged service-role MCP tools (`tool_rpc`) while preserving `#4767` workspace/cwd invariants and lease-closure ordering.

### FR5: OpenCode Live Runtime & Broker Wiring

`createOpencodeRuntimeLauncher()` (`apps/web-platform/server/opencode-launcher.ts`) dispatches through the runtime-neutral `Executor` client instead of bare `nodeSpawnFn()`; `opencode-route-config.ts` adopts the `"broker"` credential shape (zero env-key slot); `opencode-model-config.ts` supports verified live packed-plugin digests (`synthetic: false`) and explicit repo-local Bash tool policy validated against real `opencode v2.5.1` in `D7-01`.

### FR6: Art. 17 Cross-Host Workspace Erasure & Zero-Snapshot Compliance

Every tenant workspace copy and ephemeral session artifact on the dedicated `hel1` `cpx32` executor lives strictly on LUKS-encrypted storage or tmpfs (never unencrypted root disk), integrates with the cross-host Art. 17 erasure ledger (`workspace_tree_erasure_requests` / `workspace_tree_erasure_done`, migration `195`, `server/account-delete.ts`) within `W38`'s 300s propagation window, and maintains `0` host backups/snapshots.

### FR7: Coordinated Legal & Compliance Closure (`#9851`–`#9853` -> `W32`)

Wave 0 produces the full Art. 35(7) DPIA draft, external French counsel ePrivacy Q-1 brief (`#9853` State C), DPA Schedule 4 **TOM 19** + TOM 18 `ENTITLED_EGRESS_DOMAINS` draft, Art. 32 Cross-Cutting TOM transition draft (`#9851`), ADR `#9854` draft, and `#9852` `checkout/route.ts` `"scale"` guard — all staged dark until atomic unlock at Stage-3 PR D / `W32` (post-`2027-01-10` `#14416`).

### FR8: Zero-SSH Observability & Alerting Within Existing Vendor Cliffs

Executor spawn/crash classification, cold-start and tool I/O latency, per-session cgroup peak memory, `active_sessions >= 4` capacity tripwire, and broker UDS/revocation errors emit structured telemetry mirrored to Sentry and monitored via **Sentry cron monitors (`$0.78/mo`)** — consuming `0` Better Stack uptime slots (`10/10`) and `0` Better Stack heartbeat slots (`19/20` before `+$20/mo` cliff) — with zero-SSH runbooks (`hr-no-ssh-fallback-in-runbooks`).

## Technical Requirements

### TR1: Immutable Terraform Provisioning & Boot-Time Delivery (`hr-all-infrastructure-provisioning-servers`)

All executor host infrastructure, `soleur-opencode-broker` (`UID 1002`) container wiring, and host scripts ship exclusively via Terraform + cloud-init image-bake (`local.host_script_files`, preserving the `32,768 B` `user_data` ceiling and `hr-fresh-host-provisioning-reachable-from-terraform-apply`). Zero live SSH edits to `web-1` and zero edits to `apparmor-soleur-bwrap.profile` on `web-1` (`triggers_replace` isolation). Per-DC `hel1-dc2` `cpx32` stock preflight (`stock-preflight-gate.sh`) and Hetzner server-slot accounting (`7/10` live -> `8/10` with executor; request `10→20` raise before Node #2) are mandatory pre-apply gates.

### TR2: Two-Tenant Hostile Bash Red-Team Merge Gate (`S6` / `D7-14`)

No Stage-1 executor flag may be enabled without passing an automated two-tenant hostile Bash isolation suite on the exact production image/host proving denial of: cross-tenant workspace/FS traversal, `/proc` enumeration, `ptrace`/`process_vm_readv`/`process_vm_writev`, control-UDS & sibling-UDS connect, `SO_PEERCRED` spoofing, single-use `capabilityToken` replay, private-net (`10.0.1.0/24`) & IMDS (`169.254.169.254`) egress, fork-bomb/memory exhaustion, and placement-claim forgery — each paired with an unfiltered positive control.

### TR3: `ADR-325` Decision 1 Carrier Re-Measurement (`S3` / `D7-05` & `D7-13`)

Before `#11637` credential brokering runs on the new executor, re-measure `ADR-325` criteria 1, 5, and 6 plus carrier behavior (`iron-proxy v0.56.0`, `egress-hook`, `NO_PROXY`, `GIT_ASKPASS`, `NODE_USE_ENV_PROXY=1`, name-constrained ephemeral CA) inside the exact chosen sandbox runtime, and confirm `#13946` fork-network admission parity.

### TR4: Pre-Committed `S1a` gVisor Canary Thresholds & CFO Kill-Switch `K1`

File-I/O (`git clone`, `npm`/`bun` install, `opencode v2.5.1` + `claude` CLI streaming), cold-start latency, and per-sandbox RAM benchmarks must run on real `ext4`/LUKS block storage (never `/tmp` `tmpfs`, verified via `stat -f -c %T`) against pre-committed CTO/CFO thresholds before committing Wave 1. Failure triggers **Kill-Switch `K1`** (hard stop; mandatory Founder + CTO + CFO + CLO fork review — never auto-escalating to Robot `AX42` or TR5 shared-kernel).

### TR5: Second-Bundle Import Boundary & `.service-role-allowlist` Enforcement

The executor worker bundle ships as a separate esbuild entry point guarded by a CI import-boundary gate prohibiting `createServiceClient`, `SUPABASE_SERVICE_ROLE_KEY`, `OPENCODE_BROKER_ENCRYPTION_KEY`, and control-plane secrets (extending `apps/web-platform/.service-role-allowlist` and preserving `server/index.ts` fail-closed boot guard).

### TR6: `soleur:gdpr-gate` & Blocking CLO Counsel Attestation

Every `#9773` PR touching regulated-data paths (`GDPR_PATH_RE` in `plugins/soleur/skills/gdpr-gate/SKILL.md`: migrations/SQL, auth/launch-claims/broker custody, API routes incl. `#9852` `checkout/route.ts`) must run `soleur:gdpr-gate` at plan Phase 2.7 and work Phase 2 exit, plus blocking `soleur:ship` Phase 5.5 CLO counsel review (`COUNSEL_GATE=fire`). Zero PII and strict `#14491` D10 Lane A/B compliance govern all spikes and canaries.

### TR7: WBS Accounting Conservation & Spike-Gated `UNESTIMATED` Locks

`knowledge-base/engineering/operations/references/d7-9773-per-tenant-executor-wbs-v1.0.md` enforces: (1) zero-summing rule (no headline totals or `likely` midpoints), (2) disjoint `D7-01`–`D7-16` IDs leaving WBS v2.5 `W01`–`W45` untouched, (3) hard `UNESTIMATED` locks on all Wave-1 packages whose architecture depends on unrun empirical spikes (`D7-01`, `S0`, `S1a`, `S2`, `S3`, `S4`), (4) 3-bucket cost separation (R&D shadow labor vs non-recurring cash vs recurring infra COGS + `D7-ops/<YYYY-MM>`), and (5) explicit per-gate operator spend approvals (`$0.00` today).

### TR8: Non-Waivable External French Counsel Triggers

External French counsel MUST be consulted and their written disposition recorded before: (1) non-Jikigai flag-on of TLS-terminating `#11637` credential brokering (ePrivacy Q-1, `#9853` State C), (2) Paid Customer `#2` / first enterprise DPA, (3) any non-Hetzner or non-EEA executor vendor (`ADR-325` CLO gate), or (4) Phase 2 / Model 1 (`CLO L4`).

### TR9: Repo Ratchet & CI Registration Hygiene

Every `#9773` implementation PR must budget upfront for repo ratchets: `.dockerignore` build-script allowlists, `.service-role-allowlist`, `scripts/test-all.sh` + `lint-orphan-test-suites.sh`, `lint-trap-tempfile-ownership.py` (`os.tmpdir()` only), `lint-fixture-content.mjs` (synthesized fixtures only), `rls-fuzz` + `TABLE_GRANT_REGISTRY` if migrations exist, `test/credential-broker/` full-directory run, and dark-launched deploy probes (report-only for `>= 1` real deploy per `wg-dark-launch-deploy-gates`).

### TR10: Architecture & Roadmap Synchronization at Plan/Merge Time

Upon ADR `#9854` ratification and Stage-1 completion, update `knowledge-base/engineering/architecture/diagrams/model.c4` (adding executor supervisor, gVisor sandbox, and `soleur-opencode-broker` elements), `knowledge-base/engineering/architecture/nfr-register.md`, and `knowledge-base/product/roadmap.md` rows `4.4a`, `4.6`, `4.6a`/`4.6b`, `4.8`, and `Program Governance` soft-freeze scope.
