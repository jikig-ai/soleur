# Decision challenges: legacy R2 endpoint shrink guard (#13199 P1)

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| A. Test location and CI wiring | technical | Ruled by CTO agent, 2026-12-01: `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts`, run by the required `test-bun` job - no registration edit and no `scripts/lib` edit, which is a step 6 path. Dissent: the local affected run does not select it for a new root elsewhere; declared in the header |
| B. Shrink-only anchor | technical | Ruled by CTO agent, 2026-12-01: two inline lists, a frozen named baseline (9 and 3) and a live list that is a subset; no merge-base comparison and no data file - a merge-base check would turn red on the prescribed rollback. Dissent: one diff can edit both lists; review catches it |
| C. Census scope | technical | Ruled by CTO agent, 2026-12-01: file-level conjunction of an s3 backend opener and the legacy endpoint over all tracked files outside the knowledge base; full-path keys, block-scoped no-endpoint check, variable host fails closed, no self-exemption - it matches exactly the twelve |
| D. Skill edits in this PR | technical | Ruled by CTO agent, 2026-12-01: carry them; the web release they start is an image deploy, not an apply. Conditions: latest web release on main green and no new freeze on #12931 before arming; three workflows read after the merge. Dissent: a split would make the guard merge deploy-free |
| E. Which skill files | technical | Ruled by CTO agent, 2026-12-01: `decision-challenges-render.md` and `review-evidence-comment.md`, fence unchanged; the other errors go in the learning only - those two files own the instructions and neither has a byte ceiling |
