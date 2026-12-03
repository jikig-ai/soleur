# Decision challenges: fix2-nextjs-react-skill

Persisted headless by `soleur:plan-review` (taste and user-challenge findings are surfaced, never
silently applied). Each row records the finding, its class and the default taken without the
operator.

## Decision Classes

| # | Source | Class | Finding | Default taken | Reason |
|---|---|---|---|---|---|
| 1 | dhh-rails-reviewer | user-challenge | Drop this branch's plan/work wiring and rely on the TypeScript/Node branch's contract | Kept the wiring, byte-identical to the sibling's work clause | The issue's done-when requires plan and work to load the guidance on this branch |
| 2 | dhh-rails-reviewer, code-simplicity-reviewer | taste | Drop the detector's `--changed-files` review-trigger mode | Kept | Advisor consult and SpecFlow asked for a deterministic, tested trigger predicate |
| 3 | dhh-rails-reviewer, code-simplicity-reviewer | taste | Drop `next_agent_rules` / `next_bundled_docs` | Kept | They answer "defer to generated rules when present" deterministically |
| 4 | dhh-rails-reviewer, code-simplicity-reviewer | taste | Drop the React Native / Expo exclusion | Kept | Prevents web-only review advice on native apps; small and tested |
| 5 | dhh-rails-reviewer | taste | Drop the Guard Contract mutation matrix | Kept | Plan Phase 2.12 requires it for a detector that gates a review seat |
| 6 | engineering:cto | taste | Add `next_version=` and tag checklist items `[16+]` | Partly: version-bound items name their version in text | Avoids a sixth detector key |
| 7 | engineering:cto | taste | Pin Next.js facts to the `v16.4.6` tag | Kept the canary SHA with a checked date | The skills and agent-rules docs live on canary |
