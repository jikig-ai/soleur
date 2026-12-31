# Decision challenges: #14480

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 how six `floor` rows become `measured`, when the one-row recipe and ADR-242 bar it by hand and `--incremental` reads no timings | technical | Ruled by CTO agent, 2026-12-31: the generator writes the table from a script-built seed, six named rows only, with an ADR-242 amendment - the values come from a real timings pass and 0 legs move, while a full regen moves 29 legs and conflicts with #14990 |
| D2 three more floor suites that the brief did not name measure well above the floor (`queue-ahead-conflicts` 12.2 s, `pqc-public-claim-guard` 5.6 s, `web1-g2-restore-evidence-gate` 5.4 s) | operator (scope) | Keep the six suites the brief names. The CTO advises adding the three only after #14990 lands, because they move the table median and would conflict with it |
