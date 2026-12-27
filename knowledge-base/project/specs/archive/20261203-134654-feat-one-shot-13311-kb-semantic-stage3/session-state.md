# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13311-kb-semantic-stage3/knowledge-base/project/plans/2026-12-03-feat-kb-semantic-stage3-hosted-rollout-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13311-kb-semantic-stage3-20261203T102247Z

### Errors
None

### Decisions
- Hosted runtime and Concierge topology (CTO T1, T2, T2-r, S4): mirror only 4 offline-core .mjs modules plus NOTICE into apps/web-platform/lib/kb-semantic/, load via native ESM import(pathToFileURL), register command_center-only kb_semantic_search MCP tool, keep SearchOverlay untouched.
- Docker weights, sharp-libvips, and dark-launch flag (CTO T3, T4; CLO L1): keep sharp-libvips-linux-x64 under private GHCR zero-conveyance with NOTICE pre-conveyance gate, bake SHA256-verified Xenova/all-MiniLM-L6-v2 weights above BUILD_VERSION/BUILD_SHA, wire kb-semantic-search flag lockstep.
- Art. 17 erasure, Legal, and Encryption Posture (CTO T5; CLO L2-L5): anchor workspace-reap-guard.ts on globalThis, run unconditional pruneDeletedKbSemanticDocs across workspace-sync and session-sync, apply verbatim CLO L2/L3 PA-2 and 6 legal doc amendments plus LEGAL_DOC_SHAS re-pin.
- Operations, web-2 parity, and 72h OOM soak (CTO T6, T7, T7-r): extend disk-monitor.sh with device dedupe and zero UUIDs in email, add disk_monitor_install_web2 twin, ship non-blocking canary probe, add Better Stack plus Sentry 72h soak follow-through.
- Issue fold-in and closing disposition (CTO T8, T9): close 13311 and 13363 on merge, keep 1715, 12525, and 4199 open behind dedicated soak tracker issue.

### Components Invoked
- soleur:plan, soleur:deepen-plan, soleur:plan-review, soleur:gdpr-gate, soleur:engineering:cto, soleur:legal:clo, soleur:engineering:infra:terraform-architect, soleur:product:spec-flow-analyzer

## Operator Constraints

- constraint: Mirror ONLY the 4 offline-core modules paths.mjs, store.mjs, embedder.mjs, search.mjs byte-identically into apps/web-platform/lib/kb-semantic/ with a mirror-parity test and NEVER mirror kb-semantic-cli.mjs.
- constraint: Verify sharp dedupes to at least 0.35.5, review sharp-libvips with CLO, bake SHA256-verified weights under /usr/local/share/soleur/models/ ABOVE ARG BUILD_VERSION and BUILD_SHA, and keep canary boot weight-free under 1536m.
- constraint: Provision dark-launch flag across server.ts and flip.sh lockstep, preserve /api/kb/search and SearchOverlay contract with zero UI changes, and route degraded onWarning states into debounced Sentry reportSilentFallback.
- constraint: Reflect CLO ruling D27 and open P1 13365 accurately in article-30-register.md PA-2 and docs/legal/ with Eleventy mirrors and legal-doc-shas.ts lockstep and trigger incremental syncCorpus cleanup on KB delete and session-sync.ts.
- constraint: Add /mnt/data/workspaces and /var/lib/soleur/worktrees checks to disk-monitor.sh, keep any new canary probe non-blocking first, and enroll a 72h OOM soak follow-through under scripts/followthroughs/.
- constraint: Check open companion issue 13363 and close 13311 and 13363 on merge while leaving 1715, 12525, and 4199 open.

## Review Phase (Panel SHA: `6654bd138094c16444e46fee7755e9e5dc68051e`)

- Coverage: `full 12/12 agents` (`single-user incident`, `code`, `design-risk: no`)
- Structural-cause roll-up:
  1. `kb-semantic-oom-soak-13311.sh` contract drift (anchor `verdict=ok` + `SYSLOG_IDENTIFIER`, `#7873` Sentry URL pin, `sweep-followthroughs.sh` exit-code contract, `tail -n 1` status parse, `OOM_SQL` window) — converged across 8 seats.
  2. `kb-semantic-service.ts` lifecycle & parity drift (Concierge vs `/api/kb/search` helper duplication, `Promise.race` backpressure/unhandled rejection, Art. 17 prune/reap/SIGTERM concurrency, `inspectIndexFileSafe` `realpathSync` safety) — converged across 8 seats.
  3. Test guard vacuity across Guards 1–4 + soak mocks — surfaced by `test-design-reviewer`.
- Dedup summary: `~92 raw -> 18 unique` (0 deferred scope-outs; all 18 fixed inline).

### Dedup-before-fixing ledger

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| Soak anchor omits `verdict=ok` & `SYSLOG_IDENTIFIER`; unpinned `SENTRY_API_BASE`/`SENTRY_ORG`; exit-code contract; `HTTP_STATUS` parse; `OOM_SQL` window | D01 soak-probe-contract-and-pin | code-simplicity-reviewer, security-sentinel, pattern-recognition-specialist, git-history-analyzer, data-integrity-guardian, test-design-reviewer, code-quality-analyst, agent-native-reviewer | review: harden 72h OOM soak probe and ops scripts (P1) |
| `Promise.race` timeout resets `queuedQueryCount` early & drops unhandled `embedQuery` rejection | D02 embed-timeout-backpressure-and-rejection | architecture-strategist, performance-oracle, code-quality-analyst, code-simplicity-reviewer, pattern-recognition-specialist | review: harden hosted kb-semantic-service lifecycle, parity, and concurrency (P1) |
| Art. 17 prune races `inFlightJobs` & upserts while OFF; untracked foreground stores survive reap; `provisionWorkspaceWithRepo` & SIGTERM drain | D03 art17-prune-reap-sigterm-safety | security-sentinel, data-integrity-guardian, code-quality-analyst, performance-oracle, legal-compliance-auditor | review: harden hosted kb-semantic-service lifecycle, parity, and concurrency (P1) |
| `workspace-sync.ts` passes `workspaceId: undefined` on non-system syncs | D04 workspace-sync-reap-guard-id | user-impact-reviewer, architecture-strategist, security-sentinel, pattern-recognition-specialist, data-integrity-guardian, code-quality-analyst | review: wire active workspaceId and start-fresh Art. 17 pruning (P1) |
| `session-sync.ts` skips prune before `!hasRemote` early return | D05 session-sync-start-fresh-prune | data-integrity-guardian | review: wire active workspaceId and start-fresh Art. 17 pruning (P1) |
| `__dirname` breaks ESM dev; `embedderInitInFlight` no-op; `hasUnembedded` table scan; tight 5s cooldown; sequential `readContentRaw` | D06 hosted-service-esm-and-perf | architecture-strategist, performance-oracle, code-quality-analyst | review: harden hosted kb-semantic-service lifecycle, parity, and concurrency (P1) |
| `/api/kb/search` unprotected flag eval throws 500; `access.organizationId ?? baseIdentity.orgId` leaks org onto solo workspace | D07 api-search-flag-isolation-and-org | user-impact-reviewer, security-sentinel, pattern-recognition-specialist, code-quality-analyst, test-design-reviewer | review: harden /api/kb/search and Concierge flag/tool gates (P2) |
| `cc-dispatcher.ts` ignores Supabase `{ error }`, serial queries w/o timeout, unguarded tool handler, schema duplication & prompt docs | D08 concierge-flag-and-tool-hardening | security-sentinel, pattern-recognition-specialist, agent-native-reviewer, code-quality-analyst, code-simplicity-reviewer, user-impact-reviewer, performance-oracle | review: harden /api/kb/search and Concierge flag/tool gates (P2) |
| Concierge skips `isIndexableKbRelativePath` & `lstatSync`; missing warm backfill/corrupt rebuild; false `degraded: false`; empty KB `E_INDEX_BUILDING`; Unicode sanitization | D09 concierge-service-security-and-parity | security-sentinel, user-impact-reviewer, architecture-strategist, pattern-recognition-specialist, agent-native-reviewer, data-integrity-guardian, code-quality-analyst, performance-oracle | review: harden hosted kb-semantic-service lifecycle, parity, and concurrency (P1) |
| `inspectIndexFileSafe` uncaught `realpathSync` & false `symlink` on EACCES/EIO | D10 inspect-index-safe-errors | code-quality-analyst | review: harden hosted kb-semantic-service lifecycle, parity, and concurrency (P1) |
| `/api/kb/search` drops indexed `.md` matches on punctuation & 0-hit substring queries | D11 hybrid-punctuation-and-substring-parity | user-impact-reviewer, data-integrity-guardian | review: harden hosted kb-semantic-service lifecycle, parity, and concurrency (P1) |
| Sentry debounce key uses `hashUserId`; missing `message`/`tags: { code }`; `observability.ts` 10/18 codes | D12 sentry-observability-parity | pattern-recognition-specialist, code-quality-analyst | review: harden hosted kb-semantic-service lifecycle, parity, and concurrency (P1) |
| CLO L6–L10 legal disclosures (retention, delete-only prune, Sentry HMAC & `mirrorWithDebounce`, Concierge/Anthropic PBC, polish, `NOTICE` header, SHA re-pin) | D13 legal-disclosures-clo-l6-l10 | legal-compliance-auditor, git-history-analyzer, code-quality-analyst | review: apply CLO L6-L10 legal disclosures and doc accuracy fixes (P1) |
| `lib/kb-semantic/types.ts` `dims` vs runtime `dimensions` + missing exports | D14 kb-semantic-types-alignment | architecture-strategist | review: harden hosted kb-semantic-service lifecycle, parity, and concurrency (P1) |
| `Dockerfile` `COPY --from=builder` serialization; `bake-kb-semantic-weights.mjs` simplification & `umask`; `kb-semantic-canary-probe.mjs` `resolveModelDir` | D15 docker-baker-and-canary-cleanup | performance-oracle, code-simplicity-reviewer, code-quality-analyst, pattern-recognition-specialist | review: harden 72h OOM soak probe and ops scripts (P1) |
| `disk-monitor.sh` `du -xsh`/`sed -n 1,5p`/cache/single `df`; `ci-deploy.sh` `200>&-`/`env -i`; `probe-kb-semantic-stage3.sh` `grep -m1`; `flip.sh:755` `${ENV_VAR}` | D16 ops-scripts-hardening | performance-oracle, code-quality-analyst, user-impact-reviewer, security-sentinel, agent-native-reviewer | review: harden 72h OOM soak probe and ops scripts (P1) |
| Guard 1–4 & soak & Concierge & AT4 test vacuity + new `bake-kb-semantic-weights.test.ts` | D17 test-suite-vacuity-hardening | test-design-reviewer, git-history-analyzer | review: close guard and unit test vacuity findings (P1) |
| `ADR-337` symbol/T-number drift, plan `downloadAndStageFile`, `paths.mjs` gitignore negation rule | D18 docs-and-gitignore-negation | architecture-strategist, git-history-analyzer, legal-compliance-auditor, data-integrity-guardian | review: apply CLO L6-L10 legal disclosures and doc accuracy fixes (P1) |
