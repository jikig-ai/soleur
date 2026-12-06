# Tasks — feat-one-shot-sharp-edges-insert-not-append

Plan: `knowledge-base/project/plans/2026-12-05-fix-compound-insert-bullets-not-append-plan.md`

## 1. Setup

- 1.1 `git fetch origin main`; confirm neither target file changed on `origin/main` since the merge base (re-measure `wc -c plugins/soleur/skills/compound/SKILL.md`; headroom math in the plan assumes 56949 B).

## 2. Core Implementation

- 2.1 `plugins/soleur/skills/compound/SKILL.md` — Edit A: replace the step-3 edit-surface clause with the "inserted beside its closest related bullet, never last in its list (two PRs' tail bullets conflict in the merge queue, #13545)" wording, keeping "After the append, run" (test-pinned).
- 2.2 Same file — Edit B: `(single bullet append)` → `(single bullet insert)`.
- 2.3 Same file — Edit C: delete the sentence " This feeds insights back into the instructions that directly govern behavior, preventing repeated mistakes." from the Route Learning to Definition preamble.
- 2.4 Leave the "Error prevention" example bullet (anchor "the catalogue lives in references/ since #8302") untouched.
- 2.5 `plugins/soleur/skills/plan/references/plan-sharp-edges.md` — insert the `**Adding an entry:** …` paragraph + blank line after the "Plugin root in this file" paragraph (new line 5), before the first bullet. Insertion only.

## 3. Testing

- 3.1 Run plan AC1–AC6 (greps, `lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"`, headroom >= 50 B — expected 57, numstat deletions = 0, diff-scope).
- 3.2 Commit both files in one commit; do not touch `.gitattributes`, `.mcp.json`, or any operator-hold file.
