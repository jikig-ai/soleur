# Decisions: feat-one-shot-14815-vibe-roadmap-exception

Headless planning on 2026-12-28 for draft PR `#14887` (recording the `#13980` soft-freeze exception for PR `#14815` / `#14819` / `#14821` in `knowledge-base/product/roadmap.md`, mirroring PR `#14518`). Zero unresolved technical forks; all choices below are narrow documentation/placement taste calls grounded in PR `#14518`, `ADR-359`, and the 2026-12-27 Mistral Vibe brainstorm.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 Place Mistral Vibe in `Post-MVP / Later` (`L47`) rather than `### Phase 4: Validate + Scale` | taste | Accepted: Mistral Vibe is a secondary local CLI surface off the Phase 4 Segment B critical path (`#14821` is already in the `Post-MVP / Later` milestone, and the 2026-12-27 brainstorm explicitly places it in `Post-MVP / Later`, unlike hosted OpenCode `#14404` which feeds Phase 4 `4.4`/`4.5` Segment B validation). |
| D2 Bump `last_updated: 2026-12-28` while keeping `last_reviewed: 2026-12-25` | taste | Accepted: honors `L35` freshness honesty — this PR records a targeted governance exception rather than conducting a full CPO weekly review of the roadmap. |
| D3 Include a `## Current State` `Post-MVP / Later` cross-reference and provenance footer note alongside the Program Governance sub-bullet and row `L47` | taste | Accepted: mirrors PR `#14518`'s three-anchor structure (Program Governance + Current State + table row) without adding any frozen open/closed count to `## Current State`, and keeps the provenance footer timeline current. |
| D4 Use `P3` priority in `L47` and `Refs` (not `Closes`) in PR `#14887` | taste | Accepted: matches the live GitHub `priority/p3-low` labels on `#14819` and `#14821` (preventing weekly CPO cron priority-mismatch flags); `#14819` is already closed by PR `#14815` and `#14821` remains open until its four unblock gates clear. |
| D5 Brand-survival threshold `none` | taste | Accepted: matches PR `#14518` (`Reviewed-Risk-Tier: none`); internal governance doc only, zero public claims, zero runtime or legal changes. |
