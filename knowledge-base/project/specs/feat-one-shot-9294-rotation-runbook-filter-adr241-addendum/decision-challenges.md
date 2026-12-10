# Decision Challenges: feat-one-shot-9294-rotation-runbook-filter-adr241-addendum

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Where `::error` goes in the step-3 alternation (append at the end vs prepend) and whether R3's pin is updated | technical | Ruled by CTO agent, 2026-12-10: append `\|::error` at the end of the alternation and update R3's pinned string in the same change - R3 pins the old string with its closing quote, so any placement breaks it, and appending is the smallest diff. |
| Behavioural row in addition to the R3 phrase pin, and how large the guard design should be | technical | Ruled by CTO agent, 2026-12-10: A-plus-single-assertion - the R3 pin already covers deletion; keep one behavioural row R3b that fails on an empty extraction; drop the emit-site assertion, count, negative control and reorder row (they guard drift with no known incident). Simplicity reviewer (sonnet) had recommended dropping R3b entirely; the CTO kept the single assertion. |
| "Registry ratchet" glossary term from proposal 13751-08 | technical | Ruled by CTO agent, 2026-12-10: hold the term back and file a tracking issue; write only ratchet lane, seat and runner-changed - no file defines the term and a glossary entry needs a real definer. |
| `scripts/affected-tests.sh` in proposal 13751-08 does not exist | technical | Ruled by CTO agent, 2026-12-10: cite `scripts/test-all.sh --affected` (ADR-242) - `scripts/affected-tests.sh` does not exist; scope unchanged. |
| Guard Contract, Observability and Split Assessment sections kept (shortened) | taste | Simplicity reviewer found them heavy for a ~10-line change; kept in shortened form because deepen-plan halts on a missing Guard Contract or Observability section when the diff touches apps/web-platform/infra. |
| Scope: two issues, one compound lesson and two approved captures in a single PR | operator (scope) | Operator-directed in the invocation; no challenge raised. |
| No production write in this PR | operator (production-mutating) | Operator-directed constraint; the plan has no production command. |
