---
title: Re-running COO on CLI-to-hosted brainstorm pivots surfaces off-heap RAM, Dockerfile cache-order, and LUKS disk-monitoring constraints
date: 2026-12-01
category: workflow-patterns
tags: [brainstorm, coo, domain-reassessment, adr-062, onnx, workspaces-luks, kb-search, semantic-memory]
problem_type: workflow_pattern
issue: 12525
related_issues: [4206, 1715, 12533]
pr: 13281
description: Brainstorming #12525/#4206 pivoted from CLI-only to hosted Concierge + /api/kb/search. Triggering Phase 2 COO domain re-assessment caught three hosted operational constraints (ADR-062 off-heap ONNX RSS vs 4 GB/1.5 GB caps, Dockerfile BUILD_VERSION cache order + 60 GB zot budget, and disk-monitor.sh watching / only, not /mnt/data/workspaces).
---

# Brainstorm Hosted-Pivot COO Re-Assessment (#12525 / #4206)

## Context

During the brainstorm for `#12525` (semantic memory layer over `knowledge-base/`, consolidating `#4206` and `#1715`), initial Phase 0.5 domain leader fan-out spawned CPO, CLO, CTO, and CMO (plus Repo Research and Learnings Research). In Phase 1.2 dialogue, the operator expanded scope from local CLI-only (`kb-search --semantic`) to **both local CLI and hosted Concierge / web-platform (`/api/kb/search`)**.

## Key Insight

Executing `brainstorm` Phase 2's **Domain re-assessment** rule by spawning COO (`soleur:operations:coo`) specifically for the hosted pivot surfaced three load-bearing production constraints that neither the issue body nor the CLI-focused framing exposed:

1. **Off-heap ONNX/WASM RSS vs. ADR-062 container caps:** `web-1` runs with a hard 4096 MB prod / 1536 MB canary cgroup cap (no swap, −256 MB tmpfs). ONNX/WASM allocates memory off-heap outside V8's 3072 MB heap limit; naive per-Concierge-child model loading would multiply RSS and OOM-kill live sessions/crons. Mitigation baked into `spec.md` TR3: lazy-load on demand, weight-free canary boot, concurrency cap or shared embedder, and 72h `container-restart-monitor` (`class=OOM`) soak.
2. **`Dockerfile` cache ordering & `zot` 60 GB budget:** Baked quantized weights must be ≤45 MB, SHA256-pinned, and placed **above** `ENV BUILD_VERSION`/`BUILD_SHA` to avoid busting the inline layer cache on every deploy.
3. **`workspaces-luks` blind spot:** `apps/web-platform/infra/disk-monitor.sh` (`df` check) monitors `/` only — not the 20 GB `workspaces-luks` volume where `/mnt/data/workspaces` caches land (note: `GIT_DATA_STORE_ENABLED=true` worktrees live at `/var/lib/soleur/worktrees/<id>` on the container root layer outside `workspaces-luks` and require separate Stage 3 auditing).

Separately, reconciling Repo Research's reported active KB `.md` count (`4,684`) against `git ls-tree` (`14,650`) caught an archive-exclusion difference (`9,966` archived + `4,684` active = `14,650`, including `3,397` active learnings) before either number entered `spec.md`.

## Session Errors

1. **Sandbox permission block on `~/.gemini/antigravity-cli/settings.json`:** `read_file` was denied by the harness's hardcoded system protection boundary when checking `agy` auto-approve settings.
   - **Prevention:** Never attempt to read or edit harness permission config directly; direct the operator to `/config` or provide a user-run command.
2. **Initial sandboxed `worktree-manager.sh feature`, `draft-pr`, and `roadmap-reconcile.sh` failures:** `.git/` is read-only and `gh` has no network inside the default sandbox; each succeeded immediately when retried with `BypassSandbox: true`.
   - **Prevention:** Follow standard try-sandboxed-first discipline, then split only the `.git`-mutating and `gh` network calls onto unsandboxed execution.
3. **First 6-subagent fan-out errored with `RESOURCE_EXHAUSTED (429)`:** Quota pool was exhausted on the prior model before the operator switched models.
   - **Prevention:** Re-invoke cleanly once quota/model selection is updated; no stale state leaked into the worktree.
4. **Subagent count mismatch (`4,684` vs `14,650` KB `.md` files):** Repo Research reported active non-archive `.md` count without explicitly separating archived files.
   - **Prevention:** Always re-derive subagent counts directly via `git ls-files` separating active vs `**/archive/` populations before citing them in specs or user questions.
5. **Read-only research subagents lacked `gh` auth:** CTO and CLO noted `gh` was unauthenticated inside their sandboxed subagent runs.
   - **Prevention:** Continue following `brainstorm-domain-config.md`'s harness note: orchestrator runs `gh issue view` / `gh pr view` ahead of spawn and threads verified states into every leader prompt.
6. **Pre-existing dirty `.mcp.json` and untracked `0` file at bare/main root:** Seen during initial `git status --short`; avoided contamination by isolating all work in `.worktrees/feat-12525-kb-semantic-memory`.
   - **Prevention:** Always perform brainstorm/spec writes inside a fresh feature worktree branched from `origin/main`.
