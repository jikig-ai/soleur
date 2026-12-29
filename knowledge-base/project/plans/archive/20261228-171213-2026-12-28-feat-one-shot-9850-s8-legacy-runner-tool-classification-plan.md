---
title: "Stage-0 Spike S8 (#9850): Legacy-Runner Tool-Family Classification & Resume Persistence"
branch: feat-one-shot-9850-s8-legacy-runner-tool-classification
issue: 9850
epic: 9842
adr: ADR-355-tenant-sandboxed-executor-topology.md
status: ready
date: 2026-12-28
---

# Plan: Stage-0 Spike S8 (`#9850`) — Legacy-Runner Tool-Family Classification & Resume Persistence

## Overview

Stage-0 desk + executable AST/simulation spike for Epic `#9842` (`ADR-355`, `status: proposed`) answering the two questions of `#9850` at **`$0.00` incremental cloud spend**:

1. **Tool-family classification (legacy `agent-runner.ts` + `cc-dispatcher.ts`):** Which MCP tool families run `in-executor`, which require a control-plane `rpc-proxy` (`tool_rpc`), and which are `left-out` of the executor, backed by automated TypeScript AST transitive import-closure evidence (`file:line`) and a mutation-tested second-bundle import-boundary gate extending `apps/web-platform/.service-role-allowlist`.
2. **Resume & transcript persistence:** How SDK session resume and `$HOME/.claude/projects` transcripts behave across sandbox death, redeploy, and node move (comparing ephemeral per-session `$HOME` + `#9538`/`#13389` DB history replay against persistent per-tenant `CLAUDE_CONFIG_DIR`), plus an executable simulation of both `cc-dispatcher` (`caller-rebuild` + `_toolOrphanResetPending`) and legacy `agent-runner` (`passthrough` + catch replay) under sandbox-local `$HOME`.
3. **In-process residual exposure inventory:** Complete `file:line` register of remaining in-process `@anthropic-ai/claude-agent-sdk` / `@anthropic-ai/sdk` / CLI callers for `ADR-355` and as engineering input to `#9851` (`soleur:legal:clo` Art. 32 TOM — zero legal files edited in S8).

## Locked Pre-Run Pass/Fail Criteria (`S8-1`–`S8-6`, CTO T1–T4, 2026-12-28)

Committed to `ADR-355` prior to running measurements:

- **S8-1 (Exhaustive AST Tool-Family Inventory & Drift Parity):** Automated AST scanner discovers 100% of SDK `tool(...)` calls in `apps/web-platform/server/**/*.ts`, cross-checks `TOOL_TIER_MAP` (`server/tool-tiers.ts`), `agent-runner.ts` (`platformTools` / `platformToolNames`), `cc-dispatcher.ts` (`soleurPlatformToolsForTests`), and `plugins/soleur/.claude-plugin/plugin.json` (`mcpServers`), with `0` unclassified tools, `0` unverified `file:line` citations, and explicit accounting of the 4 defined-but-unwired `conversations-tools.ts` siblings.
- **S8-2 (Transitive Import-Closure & Secret-Custody Proof):** Automated AST transitive closure verifies every `in-executor` family (`narrate-tool.ts`) has `0` transitive privileged imports (DB/service-role/tenant-JWT/GitHub/BYOK/grants/Inngest/outbound/DSAR/fs/child_process), every `rpc-proxy` family has verified privileged closure + Stage-1 shared-LUKS vs Stage-3 remote-FS disposition, and every `left-out` surface (`plausible`, `credential_vend`, external `plugin.json` HTTP MCPs, 4 unwired `conversations-tools.ts` tools) has verified non-promotion evidence.
- **S8-3 (Second-Bundle Import-Boundary Gate & Mutation Suite):** Extends `.service-role-allowlist` to a transitive second-bundle executor boundary gate asserting `unresolved.length === 0` (fail closed on computed dynamic `import(expr)` / wildcards per CTO T1 dissent), with compliant executor positive control (`0` violations) and `>= 6` negative mutation rows (direct `service.ts`, transitive `tenant.ts -> service.ts`, `byok-lease.ts`, `github-app.ts`, `approval/grants.ts`, dynamic/evasive `import(expr)` / `getBuiltinModule` / `require`).
- **S8-4 (Resume & Transcript Persistence Simulation):** Verifies CTO T3 (Stage-1 default: ephemeral per-session sandbox-local `$HOME` + `#9538`/`#13389` DB history replay; `applyPrefillGuard` moved/scoped inside executor for warm turns; per-tenant `CLAUDE_CONFIG_DIR` deferred to S10 `#9865`) across both `cc-dispatcher` (`caller-rebuild` + Security P0-1 `_toolOrphanResetPending` latch) and legacy `agent-runner` (`passthrough` + catch replay) with `0` wedged loops, `0` prefill 400s, and `0` cross-tenant transcript leaks.
- **S8-5 (Complete In-Process Residual Exposure Inventory):** AST-verified `file:line` inventory of every in-process `@anthropic-ai/claude-agent-sdk`, `@anthropic-ai/sdk`, and host-process Claude CLI caller outside the Stage-1 `cc-dispatcher` main turn (`agent-runner.ts`, `pdf-chapter-router.ts:38`, `inngest/functions/agent-on-spawn-requested.ts:36`, Inngest `_cron-claude-eval-substrate.ts` crons, plus host-local `applyPrefillGuard`), documenting Stage-1 exposure status, target remediation stage, and strict `#9851` CLO handoff (zero legal edits in S8).
- **S8-6 (Quarantine, CI Determinism, & Zero Production Mutation):** Zero production runtime mutations (`apps/web-platform/test/helpers/real-sdk-files.ts` is the sole shared test-helper metadata entry updated for `"no session"` registration), `boundary-guard.test.ts` enforces Scan 1 + Scan 2 + mutation matrix, offline Vitest suite completes in `< 10 s` at `$0.00` spend, `ADR-355` stays `status: proposed`, and `#9842` / `#9854` / `#9851` remain OPEN.

## Deliverables

1. **Quarantined Spike Harness (`apps/web-platform/test/s8-legacy-runner-classification-spike/`):**
   - `tool-inventory.ts` — TypeScript AST scanner (using `test/approval/source-scan.ts`) that discovers all SDK `tool(...)` definitions, `TOOL_TIER_MAP` entries, runner registrations, `plugin.json` external MCP servers, transitive import closures, and in-process SDK/CLI residual callers.
   - `second-bundle-gate.ts` — Transitive second-bundle import-boundary gate prototype extending `.service-role-allowlist` with strict closed-allowlist + `unresolved.length === 0` + evasive-loader scanning.
   - `resume-simulator.ts` — Deterministic state-machine simulator modeling sandbox-local `$HOME` vs host-shared `$HOME`, warm in-sandbox `applyPrefillGuard`, `cc-dispatcher` `caller-rebuild` + `onStaleResume` + `_toolOrphanResetPending`, and legacy `agent-runner` `passthrough` + catch replay.
   - `s8-evaluator.ts` — Pure evaluator scoring `S8-1`–`S8-6` against locked `ADR-355` criteria.
   - `tool-inventory.test.ts`, `second-bundle-gate.test.ts`, `resume-simulator.test.ts`, `s8-evaluator.test.ts`, `boundary-guard.test.ts` — Deterministic offline Vitest suites (`< 10 s`, zero network, zero root, mutation-tested).
2. **Shared Test-Helper Registration (`apps/web-platform/test/helpers/real-sdk-files.ts`):**
   - Register S8 AST scanner test files mentioning `@anthropic-ai/claude-agent-sdk` as `"no session"` (data-only rows).
3. **Knowledge-Base Report (`knowledge-base/project/s8-legacy-runner-tool-classification-and-resume-results.md`):**
   - Complete classification table (every family + every tool with verified `file:line`), Stage-1 vs Stage-3 remote-FS disposition, `.service-role-allowlist` -> second-bundle gate design, resume persistence comparison matrix, and complete in-process residual list for `ADR-355` and `#9851` CLO handoff.
4. **Minimal `ADR-355` Update (`knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`):**
   - Add `Spike S8 (#9850)` locked pre-run criteria subsection, add/update S8 row in the Stage-0 criteria summary table, update T13/Consequences/Cost/NFR notes (`status: proposed` preserved, zero changes to other spikes).
5. **Learning Capture (`knowledge-base/project/learnings/2026-12-28-s8-legacy-runner-tool-classification-and-resume-findings.md`):**
   - Capture empirical drift findings (`conversations-tools.ts` 5-vs-1 split, `kb-semantic-service.ts` 211 MiB singleton, `pdf-chapter-router.ts:38` residual, `applyPrefillGuard` sandbox-local `$HOME` break, and second-bundle `unresolved.length === 0` invariant).

## Acceptance Criteria

- [ ] `S8-1` through `S8-6` locked in `ADR-355` via CTO rulings T1–T4 (`status: proposed` preserved).
- [ ] All S8 Vitest suites pass in `< 10 s` with `0` failures, `>= 6` second-bundle negative mutation rows, and Scan 1 + Scan 2 quarantine mutation rows.
- [ ] All sibling spike boundary guards (`remote-query-spike`, `gvisor-canary-spike`, `kata-canary-spike`, `s3-credential-broker-spike`), `repo-wide-containment.test.ts`, `bwrap-test-wrapper.test.ts`, `tsc --noEmit`, `eslint`, `ready-repo-scanning-guards.sh`, and `pre-push-ratchet-lane.sh` pass with `0` errors.
- [ ] Full S8 results report published at `knowledge-base/project/s8-legacy-runner-tool-classification-and-resume-results.md` with every tool family and residual exposure backed by AST-verified `file:line`.
- [ ] PR closes ONLY `#9850` (`Closes #9850`, `Ref #9842, #9854, #9851`), passes full multi-agent review (`Review-Evidence` posted), merges through merge queue, passes `deploy-arm.sh` + `soleur:postmerge`, and posts verbatim verdict comment on Epic `#9842`.
