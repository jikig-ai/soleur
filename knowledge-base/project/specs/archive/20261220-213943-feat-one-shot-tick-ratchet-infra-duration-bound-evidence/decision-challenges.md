---
title: "Decision challenges — tick ratchet infra duration-bound evidence"
date: 2026-12-20
branch: feat-one-shot-tick-ratchet-infra-duration-bound-evidence
issue: 14399
---

# Decision Challenges

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| (i) Plan AC (lane suite, syntax checks, affected gate, CI `test`, Review-Evidence) | technical | Ruled by CTO agent, 2026-12-20: tick, with one artifact cited per sub-claim - lane suite and CI `test` = run 50643037946 success on 91e308e3ce (shard `test-scripts (9/12)`, "341 passed, 0 failed"); syntax = a post-merge `bash -n` rc=0 on the head blobs, stated as post-merge; affected gate = "owned by CI at 91e308e3ce" (work SKILL.md Phase 2 exit, ADR-183), never "ran"; Review-Evidence = issuecomment-7889127493. |
| (ii) tasks.md `bash -n` / affected gate / CI `test` | technical | Ruled by CTO agent, 2026-12-20: tick - a post-merge `bash -n` is acceptable because it is reproducible and both changed `.sh` blobs are identical at head 91e308e3ce and merge 5c27b395cd; the note gives command, rc and date; the affected gate uses the prescribed `owned by CI at <sha>` + run link form; CI's 341 assertions are not presented as the parse check. |
| (iii) tasks.md review / compound / ship | technical | Ruled by CTO agent, 2026-12-20: tick - seat-guard preflight + canary and the review itself are evidenced by the Review-Evidence comment (pinned to the head; the squash `Reviewed-Commit` trailers point at earlier commits and are not cited); compound = the learning file added in 5c27b395cd; ship = merged as 5c27b395cd. |
| (iv) Disclose the earlier failed run 50642236552 | technical | Ruled by CTO agent, 2026-12-20: yes, one clause - its aggregate log reads "draft: full battery owed at ready" with every test leg SKIPPED, so no test failed; omitting it would read as hiding a red run on the same head. |
| (v) Evidence-note format | technical | Ruled by CTO agent, 2026-12-20: one inline parenthetical per box after the unchanged original text - matches the repo's `owned by CI at <sha>` tick form and keeps evidence beside its claim. |
| Brand-survival threshold | taste | Default applied: `none` - docs-only edit to two archived planning records; no user data, credential, runtime, or production surface. |
| Precedent limit (CTO residual risk) | technical | Ruled by CTO agent, 2026-12-20: a post-merge check counts only because the checked blobs are byte-identical at head and merge; it must not be reused where a file changed between review and merge. |

> **Correction 2026-12-20 (review of #14453):** row (i)'s "341 passed, 0 failed" and row (ii)'s "341 assertions"
> both name the suite's pass count, printed before its `MIN_ASSERTED` floor, not the pass verdict; the plan note cites the
> runner line `[ok] scripts/pre-push-ratchet-lane (112370ms)` from shard job 156267534146 instead. Row (v)'s "the repo's
> `owned by CI at <sha>` tick form" is the work skill's prescribed form (`plugins/soleur/skills/work/SKILL.md`),
> not a form an archived file already used. The rulings themselves are unchanged.
