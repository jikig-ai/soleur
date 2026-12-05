# Decision Challenges — feat-one-shot-sharp-edges-insert-not-append

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| Scope of the fix: change compound's general edit-surface rule + one writer-note sentence in plan-sharp-edges.md; leave the #8302 example bullet; no `merge=union` driver | technical | Ruled by CTO agent, 2026-12-05: approve-amended exactly as scoped - GitHub merge-queue support for custom merge drivers is unverified, and a prose rule at both write sites covers the property without new machinery. (Recorded in the queue file's `decision_rationale`.) |
| Budget fit for compound/SKILL.md (51 B headroom, +102 B wording): trim the non-instructional sentence "This feeds insights back into the instructions that directly govern behavior, preventing repeated mistakes." | technical | Ruled by CTO agent, 2026-12-05: approve deleting the sentence with no ceiling raise; re-measure with wc -c after the edit and cut more wording if headroom falls under 50 B - the sentence only restates the line before it, no test depends on it, and 57 B free passes the ship headroom rule without touching the gate. |
| plan-sharp-edges.md has no existing "writer note at the top"; create one as a new paragraph after the plugin-root reader note | technical | Ruled by CTO agent, 2026-12-05: approve the one-line writer note at line 5, after the reader note and before the first bullet - open PRs #13266 (lines 30/97/169) and #13586/#13577 (tail lines 402-405) are 22+ lines clear, and the two tail-appending PRs show the exact failure the note warns about. |
| Wording "inserted beside" vs the brief's "inserted directly after" its closest related bullet | technical | Ruled by CTO agent, 2026-12-05: approve "inserted beside" in place of "directly after" - "after ... never last" contradicts itself when the closest bullet is the last line; "beside" keeps the never-at-the-end property at no byte cost. |
