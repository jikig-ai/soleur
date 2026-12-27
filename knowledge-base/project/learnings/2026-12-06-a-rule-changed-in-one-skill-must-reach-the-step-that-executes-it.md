---
title: "A rule changed in one skill must reach the step that executes it"
date: 2026-12-06
category: workflow-patterns
tags: [compound, routing, merge-queue, skill-delegation, review]
module: plugins/soleur/skills/compound
pr: 13603
---

# Learning: a rule changed in one skill must reach the step that executes it

## Problem

PR #13545 was dequeued from the merge queue once (its second dequeue) because two PRs had each appended a bullet to the end of `plan/references/plan-sharp-edges.md`. compound's route step told agents to give each file "a single bullet-point append", so every routed learning landed at the same tail.

## Solution

compound's step 3 now says a routed bullet goes beside its closest related bullet, "never last in its list". `plan-sharp-edges.md` gained a writer note with the same rule. Review added the rule to the two places that actually write a routed bullet: compound-capture Step 8.4 and `commands/sync.md` Phase 4 Accept.

## Key Insight

The plan edited the skill that STATES the rule and left the skill that EXECUTES it. compound says "See compound-capture Step 8 for the full flow", and a direct `soleur:compound-capture` run never loads compound's text. When a rule changes, follow every delegation out of the edited section and put the rule on the executing step.

A second, smaller point: "never as the last line" named the wrong boundary. A `## Sharp Edges` list usually ends before its file does, so the conflict point is the end of the LIST.

## Session Errors

1. **First `gh issue create` blocked for a missing milestone and filing exit (planning phase).** Recovery: re-filed with `--milestone` and the filing-exit lines (#13602). Prevention: already hook-enforced.
2. **Planner wrote decision-challenges rulings as "Mechanical, decided in planning", failing the ruling-shape gate.** Recovery: one batched CTO spawn, rows rewritten. Prevention: already gate-enforced.
3. **Changing "After the append" broke `route-budget-fit.test.sh` (rc=1).** The plan's check for pinned strings grepped `plugins/soleur/test`, `scripts` and `tests`, and missed skill-local `plugins/soleur/skills/*/test/`. Recovery: reverted the word. Prevention: search pins repo-wide with `git grep -lF '<exact string>'`, never a chosen directory list.
4. **The affected-test gate returned budget-deferred (rc=6) with four `[KILLED]` suites.** Recovery: ran every direct consumer suite of the changed files; all green. Prevention: none needed; budget-deferred is a designed outcome and CI is the authoritative gate.
5. **A 30-minute Monitor expired with no event because the gate ran longer.** Recovery: read the rc file directly. Prevention: one-off.
6. **markdownlint MD038/MD022/MD032 in the plan and session-state.** Recovery: fixed and committed. Prevention: lint every branch markdown file (`git diff --name-only origin/main...HEAD`), not just the files staged in the last commit.
7. **The rule change missed its executing delegate (compound-capture 8.4, sync.md).** Recovery: review caught it; fixed inline. Prevention: bullet routed to `plan/references/plan-sharp-edges.md` ("A plan that changes a rule in skill A must carry it to the step that EXECUTES it").
8. **"#13545 was dequeued for this" was written before checking the timeline.** It was dequeued twice and only the second was a tail-bullet conflict. Recovery: the note and the Problem section now say it was dequeued once for this. Prevention: already covered by the rule that a claim lifted from an issue is a precondition to verify.
