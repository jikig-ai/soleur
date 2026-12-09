# Decision challenges — feat-one-shot-13688-10538-owner-confirmation-markers

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Separator for the markers the CLO ruling does not specify (13-11 H1 and "Owner's words" markers, 17-11 "Owner items" marker, zot "What this does not do" marker): blank-line-separated blockquote (A) vs a joiner line (B) | technical | Ruled by CTO agent, 2026-12-09: A - blank-line separation is the house idiom for stacked markers (13-11 lines 69-73; MD028 disabled in .markdownlint.json), while B would merge the marker into the preceding blockquote paragraph and change how existing text renders; file 1 (10479) keeps the ruled joiner and each marker matches its host bullet's indent. |
| The ruling's relay time 08:11:15Z vs GitHub created_at 08:11:16Z and 08:11:18Z on comments 7544706139 and 7544706876 | technical | Ruled by CTO agent, 2026-12-09: Apply the ruling text unchanged, with no correction - each relay body carries its own stamp of 08:11:15Z, which is what the ruling cites, and the 1 to 3 second gap to the API created_at is posting latency, so the ruling does not mismatch its source and the brief binds the PR to the ruling verbatim. |
| Position of the new zot addenda key | technical | Ruled by CTO agent, 2026-12-09: Place addenda directly after related and before the closing frontmatter delimiter - this follows the 2026-11-13 sibling's related-then-addenda order and appends to the existing key list without reordering it. |
| Plan-review (simplicity) taste finding: trim Cut List, Scope Check, Premise Validation and boilerplate from a plan for six verbatim insertions | taste | Kept as written: Scope Check, Property and Cut Lists, User-Brand Impact and Domain Review are sections the plan and deepen-plan gates require; the work phase can skip them, since the Anchor table, phases, fidelity script and post-merge steps carry the work. |
