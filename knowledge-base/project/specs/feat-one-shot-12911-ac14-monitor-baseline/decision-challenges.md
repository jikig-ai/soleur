# Decision challenges: feat-one-shot-12911-ac14-monitor-baseline

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 leave the dated cutover runbook and ADR-328 wording as is, since the brief fixes the change at two files | taste |  |
| D2 hold auto-merge arming until a web-platform deploy on main succeeds | operator (schedule) | Stated in the brief: take the PR to ready, do not arm before a deploy on main has succeeded again |
| D3 no manual apply dispatch | operator (production-mutating) | Stated in the brief: #12931 requires a typed go for each dispatch |
