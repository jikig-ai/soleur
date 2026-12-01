# Decision challenges: ADR-329 R2 amendment (#13199 P0)

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| A. Section placement and heading date | technical | Ruled by CTO agent, 2026-12-01: after the Decision's closing "Status flips to `accepted`" paragraph, before `## Consequences`; heading takes the authoring date, the body the ruling's date - PR 13169's hunks sit in Decision 4 and at EOF |
| B. Section body | technical | Ruled by CTO agent, 2026-12-01: an attribution line and the item 1 text verbatim, nothing else - the ruled text already carries target, legacy-in-force and status scope. Amended at review the same day: the attribution cites item 1 only and names the epic separately |
| C. Pointer under the H1 | technical | Ruled by CTO agent, 2026-12-01: one blockquote before `Plan:` - the unchanged title must not mislead, and the text must not imply the move happened |
| D. Cost Impacts lead | technical | Ruled by CTO agent, 2026-12-01: "Lower than what was billed, after the last Pro period …", lead only - "booked burn is unchanged" turns false when PR 13169 merges, and the last Pro charge covers to 2026-12-20. Amended at review the same day: both Load Balancing rows are named, and a blank line separates the lead from the retained text |
| E. Announcement on #12931 | technical | Ruled by CTO agent, 2026-12-01: one comment before arming, one line with the merge SHA after; re-read #12931 for a new freeze just before arming |
| F. "Touching only the ADR file" (7279117255 item 2) | technical | Ruled by CTO agent, 2026-12-01: the ADR is the only substantive file; this branch's plan and spec records, their archive moves and `knowledge-base/INDEX.md` are pipeline records and allowed - no workflow, Terraform or `model.c4` path is in the diff |
