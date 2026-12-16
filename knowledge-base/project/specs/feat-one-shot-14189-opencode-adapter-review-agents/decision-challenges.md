# Decision challenges — feat-one-shot-14189-opencode-adapter-review-agents

Plan: `knowledge-base/project/plans/2026-12-16-fix-opencode-adapter-review-agents-plan.md`
Mode: headless planning subagent (depth 1; no child CTO spawn available)

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Root cause of `Unknown agent` is stale installed `~/.config/opencode` copy (67 stubs) while committed generated tree already carries both stubs; treat as install-drift class rather than regenerating stubs | technical | pending - assumed: fix freshness detection/refresh and agent-registration smoke; keep existing generated stubs unchanged |
| Bootstrap mechanism for hosts whose installed copy predates the fix: freshness gate in canonical `commands/go.md` (read fresh from checkout) plus steady-state setup check in `opencode/plugin.ts` | technical | pending - assumed: add both; `/go` gate bootstraps stale hosts, plugin setup keeps future sessions fresh |
| On detected drift, auto-run the idempotent installer and stop routing with a restart instruction (rather than warning only and continuing) | technical | pending - assumed: auto-run install, emit marker, stop routing until restart so no stale agent id is spawned mid-session |
| CI spawn-verification smoke verifies registry membership via `GET /api/agent` after hermetic install (`mode: subagent`, canonical path-derived ids), not a paid model turn | technical | pending - assumed: registration is the exact gate the `subagent` tool resolves; deterministic and network-free beyond the existing live OpenCode arm |
| Brand-survival threshold `none` for this local developer-tooling change | taste | pending - assumed: none (no customer data or serving surface) |
