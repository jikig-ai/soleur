# Decision Challenges — fix2-plan-review-stack-panel

Recorded by `soleur:plan` (headless) from the plan-review panel of
`knowledge-base/project/plans/2026-11-26-fix-plan-review-stack-gated-panel-plan.md`.

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| Plans that are neither Rails nor TypeScript (about 7 of the 29 current plans) would drop from three engineering reviewers to code-simplicity alone, leaving the correctness axis empty | operator (scope) | Ruled by CTO agent, 2026-11-26: B, use soleur:engineering:review:architecture-strategist as the correctness seat whenever a plan is neither Rails nor TypeScript, listed once when the single-user-incident threshold also adds it - option A would remove an existing correctness review from about a quarter of plans and stop delete-over-fix applying to them; architecture-strategist is already in the panel and language-neutral. Dissent: it reviews structure and blast radius rather than line-level bugs. |
| Keep the panel mapping in a new lib/eng-panel.mjs rather than adding it to lib/named-panel.mjs (code-simplicity suggested merging) | taste | Kept separate: named-panel.mjs is the named CEO/design/devex panel; mixing the engineering mapping into it blurs both names, and the parity test cost is one extra extraction. |
| Keep raw script stdout as the transport in the Workflow port (lenient parseStackProbe) rather than two model-judged schema booleans (code-simplicity suggested cutting it) | taste | Kept: the script, not the model, decides the panel in both paths; the parser was made lenient after DHH and Kieran showed the strict form failed toward the defect. |
| Keep the review/SKILL.md pointer to detect-stack.sh (code-simplicity suggested dropping it) | taste | Kept, with a test that pins review's predicate sentence beside the pointer so neither changes alone - the ask names a shared helper. |
