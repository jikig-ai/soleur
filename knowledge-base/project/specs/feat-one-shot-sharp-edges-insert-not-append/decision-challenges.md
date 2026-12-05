# Decision Challenges — feat-one-shot-sharp-edges-insert-not-append

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| Scope of the fix: change compound's general edit-surface rule + one writer-note sentence in plan-sharp-edges.md; leave the #8302 example bullet; no `merge=union` driver | technical | Ruled by CTO agent, 2026-12-05: approve-amended exactly as scoped - GitHub merge-queue support for custom merge drivers is unverified, and a prose rule at both write sites covers the property without new machinery. (Recorded in the queue file's `decision_rationale`.) |
| Budget fit for compound/SKILL.md (51 B headroom, +101 B wording): trim the non-instructional sentence "This feeds insights back into the instructions that directly govern behavior, preventing repeated mistakes." | technical | Mechanical, decided in planning: route-budget-fit.md prescribes fitting within the file; the dropped sentence carries no instruction (net -7 B, 58 B headroom >= 50 B ship margin). No ceiling raise (that would have to be its own PR). |
| plan-sharp-edges.md has no existing "writer note at the top"; create one as a new paragraph after the plugin-root reader note | technical | Mechanical, decided in planning: the brief asks for the instruction at the top of the file; the only top paragraph is a reader note about the plugin root, so a dedicated one-line writer note is inserted before the first bullet (lines 1-4 are untouched by open PRs #13586, #13577, #13266). |
| Wording "inserted beside" vs the brief's "inserted directly after" its closest related bullet | technical | Mechanical (plan-review seat, applied): "after ... never as the last line" self-contradicts when the closest related bullet is the file's last bullet; "beside" keeps the adjacency and the never-last property with no contradiction (+1 B, 57 B headroom). |
