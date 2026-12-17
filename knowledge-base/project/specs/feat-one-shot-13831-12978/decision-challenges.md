# Decision challenges

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 replay a deadlocked legal-acceptance scenario or change lock order | technical | Ruled by CTO agent, 2026-12-17: replay the whole scenario() at most three times on SQLSTATE 40P01 or 55P03, log each replay, and fail on the fourth attempt or on any other SQLSTATE - on 40P01 postgres rolls the transaction back before commit, this file has no single-session lock cycle, and a lock in this file does not bind a session from another ref. Do not import the rls-fuzz helper. Do not wrap the inner transaction handle. Dissent: none. |
| D2 empty F2 gateway list: harness discriminator or assertion text only | technical | Ruled by CTO agent, 2026-12-17: count accepted gateway sockets and incomplete headers on the F2 arm, flush and stop those sockets before slicing, and fail the runtime test with never-reached, incomplete-headers, or line-mismatch - a later data event can still push a completed line after the slice, so an empty slice is not proof the request never arrived. An empty list that carries a never-reached or incomplete marker fails a different precondition than teardown. A present line list that is not the single expected CONNECT line still fails teardown. Neither shape may exit 0. Dissent: none. |
| S1 one pull request for both issues, draft 14351 stays draft, do not close 12914 | operator (scope) | Keep issues 13831 and 12978 in draft pull request 14351. Do not close 12914. |
| T1 F2 reason tokens on the remeasure line | taste | CTO devex advisory, 2026-12-17: use `candidate:F2:never-reached`, `candidate:F2:incomplete-headers`, and `candidate:F2:line-mismatch` on the remeasure line. Not applied. The plan keeps the short tokens on the arm record. Empty-list names are classifier preconditions. `line-mismatch` stays a runtime assertion. D2 named those three words. |
| T2 replay jitter and attempt text | taste | CTO devex advisory, 2026-12-17: wait 80–120ms between replays and rethrow `attempt 3/3` plus the SQLSTATE. Not applied. The helper logs each replay and fails attempt 4. A sleep is not required for the rollback the driver already performed. |
| T3 exported string union | taste | TypeScript review, 2026-12-17: export one union of the three reason strings. Not applied as a requirement. The same three spellings are the contract. A union is allowed inside that spelling. |
