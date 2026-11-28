# Decisions — feat-one-shot-12866-bastion-birth-bookkeeping

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| cost-model.md: add bastion lines and move the subtotal, or leave | technical | Ruled by CFO agent, 2026-11-28: add two COGS lines, subtotal 360.57 to 367.04, short note; Totals wait for the monthly review - a table that does not sum, or omitted active spend, is false; the owner's go had already accepted the EUR 5.99/month |
| Runbook "State in 2a: declared, not born" | technical | Ruled by CTO agent, 2026-11-28: correct in this PR - a runbook must not deny a live host; one adjacent-line conflict with #13111 accepted |
| model.c4 and model.likec4.json "DECLARED, NOT YET BORN" | technical | Ruled by CTO agent, 2026-11-28: defer to #13111, carried by a comment there and an item on #12879 - #13111 rewrites that line and regenerates the JSON, so fixing here forces conflicts in both |
| encryption-posture-ledger.json "not yet born" | technical | Ruled by CTO agent, 2026-11-28: correct in this PR, keep the `unavailable:` prefix - no other branch touches the file |
| ADR-327 birth addendum | technical | Ruled by CTO agent, 2026-11-28: no edit, and the architecture-decision rule is not triggered - dated addenda stay true and no decision is made |
