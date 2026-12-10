# Decision Challenges: feat-one-shot-9294-rotation-runbook-filter-adr241-addendum

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Where `::error` goes in the step-3 alternation (append at the end vs prepend) and whether R3's pin is updated | technical | Resolved by constraint, no fork: R3 pins the old string including its closing quote, so any placement breaks it; append at the end (smallest diff) and update R3 in the same change. Ruled by plan author, 2026-12-10 - mechanical consequence of the test the issue names. |
| Behavioural row in addition to the R3 phrase pin, and how large the guard design should be | technical | Ruled by CTO agent, 2026-12-10: A-plus-single-assertion - the R3 pin already covers deletion; keep one behavioural row R3b that fails on an empty extraction; drop the emit-site assertion, count, negative control and reorder row (they guard drift with no known incident). Simplicity reviewer (sonnet) had recommended dropping R3b entirely; the CTO kept the single assertion. |
| "Registry ratchet" glossary term from proposal 13751-08 | technical | Followed the approved proposal: held back until a definer exists (glossary format forbids inventing one); tracked by an issue (plan task 4.4), not written in this PR. |
| `scripts/affected-tests.sh` in proposal 13751-08 does not exist | technical | Ruled by plan author, 2026-12-10: the glossary text cites `scripts/test-all.sh --affected` (verified in the runner header and ADR-242). Wording correction to approved text, scope unchanged. |
| Guard Contract, Observability and Split Assessment sections kept (shortened) | taste | Simplicity reviewer found them heavy for a ~10-line change; kept in shortened form because deepen-plan halts on a missing Guard Contract or Observability section when the diff touches apps/web-platform/infra. |
| Scope: two issues, one compound lesson and two approved captures in a single PR | operator (scope) | Operator-directed in the invocation; no challenge raised. |
| No production write in this PR | operator (production-mutating authorization) | Operator-directed constraint; the plan has no production command. |
