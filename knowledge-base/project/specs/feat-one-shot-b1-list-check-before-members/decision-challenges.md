# Decisions of the plan phase: migration 216

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Design of the early answer | technical | Ruled by CTO agent, 2026-12-30: one inserted `IF NOT EXISTS (list row) THEN RETURN` in front of 203's statement, every other byte of 203 stays - plpgsql never plans or runs a statement it does not reach, so no query plan can bring the member read back, and the second list check still refuses if the function ever stops being STABLE. Rejected: dropping the list from the deciding statement (loses the backstop), one statement that joins from the list (depends on the plan). Dissent: the second check is a branch that no test can reach. |
| What verify/203 becomes | technical | Ruled by CTO agent, 2026-12-30: fix its two defects here (no `check_name`, role name `PUBLIC` in upper case), keep every assertion, and add two assertions over all verify files - it can never pass today and would block deploys once #9471 is fixed. Dissent: it is a defect of 203 inside a pull request for 216. |
| Proof of "does not read" and production pin | technical | Ruled by CTO agent, 2026-12-30: scan counters with two controls (a listed workspace; 203's body restored by the down), verify/216 pins STABLE and that the body starts with the fragment, both verify files run on the live test database, a read-only read of production after the release and again right before the flip - `verify-migrations` is skipped on normal releases. No mutation-battery row. Dissent: until #9471 is fixed the production pin is a procedure, not a gate. |
| ADR-325 and the assessment | technical | Ruled by CTO agent, 2026-12-30: one dated marker each, no new amendment; the assessment must not say that the condition is met - the decision already stands in ADR-325. The CLO agent confirms the wording. Dissent: the line in the assessment could wait for part (b). |
| Migration number | technical | Ruled by CTO agent, 2026-12-30: keep 216 and tell #9051, which carries 216 to 232 on its branch; check the number before the first push and before the merge - skipping past 232 would put all of its files below the highest applied one. Dissent: #9051 pays the cost. |

## Records that are not rulings

- **Plan-time sign-off (single-user incident).** Ruled by CPO agent, 2026-12-30: approved with changes (exact user impact, order 216 live - public text live - flip, rollback rule covers running web hosts), all applied - the migration meets the condition behind P-1. P-2 is not lifted by this. Dissent: the flip script itself could run verify/216.
- **Review findings on the plan.** Applied from data-integrity-guardian and code-simplicity-reviewer, 2026-12-30: md5 of the live body in the production read, live cases again on the final bytes, the down refuses unless 216's body is live (stricter than the CTO ruling, same direction), complete rollback recipe, one marker in the assessment as ruled. Not taken: cutting the table of wrong bodies to two rows, because the CTO ruling on proof relies on it.
