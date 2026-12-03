# Decision Challenges — fix2-ai-elements-chat-screens

Headless planning run (operator away). Technical forks were ruled by one batched
`soleur:engineering:cto` consult; taste rows record plan-review findings that were not applied, with
the reason. `soleur:ship` renders this table into the PR body.

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| T1 Detector location: skill-owned script vs shared plugin scripts directory | technical | Ruled by CTO agent, 2026-11-26: keep plugins/soleur/skills/ai-elements/scripts/detect-ai-chat.mjs and call it via the CLAUDE_PLUGIN_ROOT form - cross-skill script calls already exist (plan calls archive-kb, review calls frontend-anti-slop) and the shared scripts directory has no reason to grow |
| T2 Detector shape: drop the feature-text regex, keep --dir and --files-from, yes or no with a reason, exit 0 | technical | Ruled by CTO agent, 2026-11-26: adopt the cut detector with unreadable input answering yes and a missing token making the caller apply the check - removes the fragile phrase regex and the bash wrapper while staying fail-closed; keep the reason prefixes fixed so tests anchor on them |
| T3 Exact versions in a dated block, no freshness checklist row in this PR | technical | Ruled by CTO agent, 2026-11-26: keep the dated verified block as a floor and re-verify against the shadcn/ui AI Elements docs when the install-time lookup disagrees - the brief asks for versions; one tracking issue for a freshness row is filed once the GitHub credential works and the PR references it |
| T4 No work/SKILL.md edit; the plan writes an explicit first task that loads the skill | technical | Ruled by CTO agent, 2026-11-26: no work body edit and reach work through the exact plan task plus the skill description - work has 36 bytes free, below the 50-byte margin, and an explicit task reaches work in user repos where the plan-prescribed-skills rule is not loaded |
| T5 Breadth of the review trigger and its false positives | technical | Ruled by CTO agent, 2026-11-26: accept the broad trigger, extend the hand-rolled stream patterns to .ts and .js files, and open the reference with an explicit N/A exit - a missed frozen-reply screen costs end users more than a checklist read costs the reviewer |
| T6 Review design pass: one stack-skill mechanism shared with the sibling stack-skill branches | technical | Ruled by CTO agent, 2026-11-27: delete plan-stack-skill-routing.md and add an ai-elements row to the Built-in stack skills (always runs) table in plan-community-discovery.md with the siblings' headings and wording; keep the first-task sentence inside the row - two always-run mechanisms in one phase drift, and different text on the same lines conflicts at merge |
| T7 Amends T4: add the siblings' byte-identical work/SKILL.md Stack Skills line | technical | Ruled by CTO agent, 2026-11-27: add it - the merged tree carries it once either way and identical edits merge cleanly; this branch alone leaves 8 bytes free in work, below the 50-byte margin, so the coordinator re-measures work after the first sibling lands |
| T8 Pointer path form in plan 1.5 | technical | Ruled by CTO agent, 2026-11-27: use the CLAUDE_PLUGIN_ROOT form, byte-identical to the nextjs-react branch - a repo-relative path does not resolve in a user repo; the typescript-node branch must switch to it too, and the two other repo-relative pointers in plan get a follow-up issue |
| Plan review asked to drop the exact versions from the skill (DHH finding 7) | taste | Not applied: the brief asks to document the verified path with versions; kept as a dated floor per T3 |
| Plan review asked to make the UI SDK opt-in only or wait for 1.0 (CTO finding 7) | taste | Partly applied: the brief asks to recommend it, so it stays a recommendation, with a pin, the shipped-docs read, min-release-age and an only-when-needed caveat |
| Plan review asked for an eval-harness run of an agent following the skill (CTO finding 5) | taste | Not applied: the operator forbade eval-harness and LLM API calls in this run; recorded as a known gap in the plan |
