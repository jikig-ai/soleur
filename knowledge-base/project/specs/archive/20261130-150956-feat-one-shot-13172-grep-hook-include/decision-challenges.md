# Decision challenges: feat-one-shot-13172-grep-hook-include

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 how the hook keeps a caller's `--include` effective | technical | Ruled by CTO agent, 2026-11-30: inject `--include=.env --exclude=.env` when the caller's first filter is an include - only this option leaves the caller's arguments unedited and always parses the .env exclusion first. Dissent: the residues under-report silently, which is worse than over-reporting, but need contrived input |
| T2 closing LIMIT 1 (an explicit `--include` matching .env) | technical | Ruled by CTO agent, 2026-11-30: out of scope, keep the LIMIT fixture - pre-existing and unchanged by this fix |
| T3 attached option values such as `-fFILE` | technical | Ruled by CTO agent, 2026-11-30: handle them with extra case arms - the miss swallows the next token and fails silently |
| T4 ADR-162 amendment | technical | Ruled by CTO agent, 2026-11-30: yes, a short dated amendment to divergence 4 - "last match wins" omits the default for unmatched files |
