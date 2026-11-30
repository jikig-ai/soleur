# Decision challenges: legacy Cloudflare ledger rows (#13198)

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Status and Renewal Date of the two legacy rows | technical | Ruled by CTO agent, 2026-11-30: Load Balancing `active` until 2026-12-21, Pro `retired` with its last charge 2026-11-21 - the paid Load Balancing term is still running (#6453), Pro follows the Code Quality row |
| `estimate` verify_by marker on the legacy Load Balancing row | technical | Ruled by CTO agent, 2026-11-30: no marker - the amount is invoice-read and ADR-121 makes a marked row an estimate |
| Date trigger for the read on or after 2026-12-21 | technical | Ruled by CTO agent, 2026-11-30: a notify-only follow-through script (exit 5, earliest=2026-12-22) with its directive on #13198 - not in this PR, whose brief excludes `scripts/`; it needs its own PR after the merge window |
| Two `active` Load Balancing rows once PR 13169 merges | technical | Ruled by CTO agent, 2026-11-30: accept until 2026-12-21 - separate charges on separate accounts |
| Legacy Pro and Load Balancing in current burn | technical | Ruled by CFO agent, 2026-11-30: exclude both - prepaid through 2026-12-20, no renewal expected |
| `cost-model.md` edit | technical | Ruled by CFO agent, 2026-11-30: no figure is false; under the brief's figures-only limit state the exclusion in the ledger row instead of the Not counted line |
| Refund request for the 2026-11-21 Pro charge | operator (money) | Not asked here; recorded on #13198 as the owner's |
