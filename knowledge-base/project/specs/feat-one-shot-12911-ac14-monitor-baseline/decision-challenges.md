# Decision challenges: feat-one-shot-12911-ac14-monitor-baseline

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 leave the dated cutover runbook and ADR-328 wording as is, since the brief fixes the change at two files | taste | Reversed in review for the runbook only: two seats found it still calling the re-capture pending, so one dated note was added. ADR-328 is unchanged |
| D2 hold auto-merge arming until a web-platform deploy on main succeeds | operator (schedule) | From the one-shot brief, which the session wrote from the failing deploys, not from the operator's own words: take the PR to ready, do not arm before a deploy on main has succeeded again |
| D3 no manual apply dispatch | operator (production-mutating) | From the one-shot brief, citing #12931, which requires a typed go for each dispatch |
