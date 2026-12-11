# Decision Challenges — `feat-one-shot-settings-team-activity-active`

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T4 `SettingsShell` test assertions: assert public ARIA contract only (`aria-current="page"` + exact count) vs. also asserting Tailwind active classes (`bg-soleur-accent-gold-fill/10`, `text-soleur-accent-gold-text`) and left-bar `span[aria-hidden="true"]` (DHH + Code Simplicity plan review) | taste | Keep ARIA + active-class/bar assertion in T4 so visual highlight removal on inactive Members is explicitly pinned; optional to trim to ARIA-only in follow-up if styling classes change |
| T5 `SettingsShell` route matrix breadth: render all 10 Settings routes in happy-dom vs. equivalence-class subset (DHH + Code Simplicity plan review) | taste | Keep full 10-route Settings matrix in T5; happy-dom cost is negligible (~50 ms) and provides exhaustive regression coverage of every visible Settings sidebar link |
