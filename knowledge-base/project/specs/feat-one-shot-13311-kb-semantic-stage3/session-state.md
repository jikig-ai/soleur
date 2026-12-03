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
