# Decision challenges — feat-one-shot-14189-opencode-adapter-review-agents

Plan: `knowledge-base/project/plans/2026-12-16-fix-opencode-adapter-review-agents-plan.md`
Mode: headless planning subagent (depth 1; no child CTO spawn available)

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Root cause of `Unknown agent` is stale installed `~/.config/opencode` copy (67 stubs) while committed generated tree already carries both stubs; treat as install-drift class rather than regenerating stubs | technical | Ruled by CTO agent, 2026-12-16: fix the stale-install class and leave the generated stubs unchanged - installed copy is the failure surface; committed stubs already exist and regenerating is a no-op; add real-tree drift assertion too |
| Bootstrap mechanism for hosts whose installed copy predates the fix: freshness gate in canonical `commands/go.md` (read fresh from checkout) plus steady-state setup check in `opencode/plugin.ts` | technical | Ruled by CTO agent, 2026-12-16: use both surfaces, keeping go.md gate outside harness-forms with no fourth resolver copy and plugin setup try/catch non-throwing tolerating missing bun - go.md is the only bootstrap surface fresh enough and plugin setup is steady-state self-heal |
| On detected drift, auto-run the idempotent installer and stop routing with a restart instruction (rather than warning only and continuing) | technical | Ruled by CTO agent, 2026-12-16: auto-run the idempotent installer, emit marker or announcement, and stop routing with restart instruction on refresh while surfacing installer refusal text - installer is safe and refuses unparseable config; continuing after refresh can still spawn a stale id |
| CI spawn-verification smoke verifies registry membership via `GET /api/agent` after hermetic install (`mode: subagent`, canonical path-derived ids), not a paid model turn | technical | Ruled by CTO agent, 2026-12-16: use hermetic install plus GET /api/agent probe with session creation and polling, expected ids from canonical walkAgents, and pure parser/verdict fixtures - registry membership is the exact subagent-tool precondition and cheapest deterministic check |
| Brand-survival threshold `none` for this local developer-tooling change | taste | Ruled by CTO agent, 2026-12-16: threshold none - change is local developer tooling with no customer data, serving surface, or irreversible production mutation |
