# Decision challenges: feat-one-shot-12911-ac14-monitor-baseline

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 leave the dated cutover runbook and ADR-328 wording as is, since the brief fixes the change at two files | taste | Reversed in review for the runbook only: two seats found it still calling the re-capture pending, so one dated note was added. ADR-328 is unchanged |
| D2 hold auto-merge arming until a web-platform deploy on main succeeds | operator (schedule) | From the one-shot brief, which the session wrote from the failing deploys, not from the operator's own words: take the PR to ready, do not arm before a deploy on main has succeeded again |
| D3 no manual apply dispatch | operator (production-mutating) | From the one-shot brief, citing #12931, which requires a typed go for each dispatch |
| D4 may the infra diff merge | technical | Ruled by CTO agent, 2026-12-01: merge is allowed - no Terraform, workflow or image consumes either infra file. Conditions: (a) the hold probe prints a line and the latest non-skipped deploy job on main is success; (b) CI is green and a Review-Evidence comment covers the exact head; (c) no run is queued, pending or in progress in the group `terraform-apply-web-platform-host` at arm time, re-checked before the merge; (d) the push apply and deploy are read to a conclusion and never dispatched by hand. Any further infra change voids it |
| D5 CUT8 grades paused, validating and maintenance as unhealthy | technical | Ruled by CTO agent, 2026-12-01: not fixed here - it fails toward rollback, never a false pass |
| D6 no test compares the monitor array with the baseline rows | technical | Ruled by CTO agent, 2026-12-01: not fixed here - capture emits one row per member and drift is loud |
