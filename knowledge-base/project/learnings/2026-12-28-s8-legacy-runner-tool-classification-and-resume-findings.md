---
title: "S8 Legacy-Runner Tool Classification, Transitive Second-Bundle Boundary, and Sandbox Resume Findings"
date: 2026-12-28
category: architecture
tags: [epic-9842, s8, adr-355, mcp-tools, service-role-allowlist, second-bundle-gate, resume-persistence, prefill-guard]
issue: 9850
pr: 14877
---

# S8 Legacy-Runner Tool Classification, Transitive Second-Bundle Boundary, and Sandbox Resume Findings

## Problem / Context

Stage-0 Spike S8 (`#9850`, Epic `#9842`, `ADR-355`) needed an exact, evidence-backed classification (`in-executor` vs. `rpc-proxy` vs. `left-out`) of every MCP tool family across legacy `agent-runner.ts` and `cc-dispatcher.ts`, an extension of `.service-role-allowlist` into a second-bundle import-boundary gate, an evaluation of CLI `$HOME` transcript persistence vs. `#9538`/`#13389` drop-resume, and a complete in-process residual exposure inventory for `ADR-355` and `#9851` (`soleur:legal:clo` Art. 32 TOM).

## Key Empirical Findings

1. **Direct-grep `.service-role-allowlist` misses transitive `service_role` reachability via `lib/supabase/tenant.ts`.**
   - `apps/web-platform/scripts/service-role-allowlist-gate.sh` checks only direct `createServiceClient|getServiceClient` references per file.
   - Live AST transitive runtime closure proved that `6` active MCP tool families (`crm`, `email-triage`, `inbox`, `auth-status`, `workspace-settings`, `conversations-lookup`) are absent from `.service-role-allowlist`, yet all `6` transitively pull `lib/supabase/service.ts` through `lib/supabase/tenant.ts` (`precheck_jwt_mint`).
   - **Prevention:** A Stage-1 executor second-bundle gate MUST walk the full transitive closure (runtime + type edges), canonicalize every path via `path.posix.normalize` and fail closed on leading-`/` absolute-path or unnormalized `@/./`/`@/../` specifiers, reject any path in `.service-role-allowlist` or control-plane secret prefixes, decode JS string/hex/unicode escapes before scanning comment-stripped source for evasive loaders (`getBuiltinModule`, `createRequire`, `dlopen`, `binding`, `_linkedBinding`, `mainModule`, bare `require`, `eval`, `Function(`), and assert `unresolved.length === 0` (CTO T1 dissent).
2. **Only `1` of `21` MCP surfaces (`narrate-tool.ts`) is pure enough to run `in-executor`.**
   - `narrate-tool.ts` (`narrate`, `summarize`) is a `1`-file leaf with `0` DB/secret/fs/network imports whose side effects already run on the control plane (`emitNarration` in `cc-dispatcher.ts:1389-1455`).
   - `kb_semantic_search` (`kb-semantic-service.ts`) anchors a shared `~211 MiB` ONNX embedder singleton on `globalThis` + an Art. 17 reap barrier (`isWorkspaceBeingReaped`), so running it inside each per-session sandbox would blow `ADR-355`'s `512 MiB` peak RAM ceiling; it belongs behind `tool_rpc` (Stage-1 shared LUKS; Stage-3 host-level embedder daemon or git-data mount).
3. **Silent builder-vs-tier drift in `conversations-tools.ts` (`5` defined vs. `1` wired).**
   - `buildConversationsTools` defines `5` tools, all spread into `agent-runner.ts:1936` `platformTools`, while `agent-runner.ts:1937` pushes only `conversations_lookup` into `platformToolNames` and `tool-tiers.ts:196` maps only `conversations_lookup` (the other `4` rely on `canUseTool`'s deny-default). Automated AST parity testing caught this immediately.
4. **AST residual scanners must inspect imported named bindings, not just module specifiers.**
   - Checking only whether a file imports `_cron-claude-eval-substrate.ts` misclassified `cron-skill-freshness.ts` as a CLI spawner, even though it imports only `setupEphemeralWorkspace` / `teardownEphemeralWorkspace`. Inspecting imported named bindings (`spawnClaudeEval` / `spawnSimple` / namespace) narrowed the true count from `24` (`19` crons) to **`23`** (`18` crons) with zero false positives.
5. **Control-plane `applyPrefillGuard` breaks on sandbox-local `$HOME` and `_toolOrphanResetPending` must survive restarts.**
   - `agent-prefill-guard.ts:235` calls `getSessionMessages()` on host-local `$HOME/.claude/projects`, which returns `[]` once Claude CLI writes transcripts inside a per-session sandbox.
   - **Solution (CTO T3):** Stage-1 default uses ephemeral per-session sandbox-local `$HOME` (with live `soleur-go-runner.ts:3378-3640` `queryReused: true` warm continuity and in-sandbox `applyPrefillGuard` for warm `--resume`) + existing `#9538`/`#13389` DB history replay (`20` msgs / `4,000` per-msg / `32,000` total chars) across crash/redeploy/node move; Security P0-1 `_toolOrphanResetPending` must clear ONLY on successful `session_id` capture (never pre-execution) and be persisted across control-plane restarts in Stage 1. Persistent per-tenant `CLAUDE_CONFIG_DIR` is deferred to S10 (`#9865`).
6. **Repo-wide guard & CI-determinism pitfalls avoided during S8 implementation:**
   - `test/bwrap-test-wrapper.test.ts` `IMPORTS_SDK` regex matches `^export\b[^;"'\`]*@anthropic-ai/claude-agent-sdk` — never put `"@anthropic-ai/claude-agent-sdk"` on the same line as a leading `export` in a `"no session"` helper file; bind a local `const` first and export separately.
   - Keep `test/` AST scanners strictly app-local (`apps/web-platform/` via `APP_ROOT`, zero 3-hop `..` paths) so `test/repo-wide-containment.test.ts` passes without widening `repo-wide-suites.ts`.
   - Memoize `moduleEdges`, `evasiveScan`, and parsed `ts.SourceFile` instances when walking overlapping transitive closures (`388`-file closure in `account-tools.ts`), and never assert `process.cpuUsage()` inside multi-threaded Vitest workers (`process.cpuUsage()` sums CPU across all parallel threads).
