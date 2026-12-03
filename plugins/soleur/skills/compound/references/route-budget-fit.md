# Fit a routed bullet to its file's byte budget

Read from compound's Route Learning to Definition step 3 when an append grows a byte-ceilinged file.

After the append, the routed file must still pass the body-budget lint: `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base HEAD origin/main)"`. Ceilings live in `plugins/soleur/test/skill-body-budget.json` and are read from the merge base, so the same diff cannot raise them. If it does not pass, fit the bullet HERE, before the route commit, by one of two routes:

1. Move the detail into a step-gated `references/` file of the target skill, and link it from the bullet.
2. Shorten the bullet. If you shorten it, list each rule clause of the learning's Solution that the bullet carried, and keep every clause or name the dropped one in the commit body.

Either way, the pointer must still match exactly one learning file: `git ls-files 'knowledge-base/project/learnings/**' | grep -cF '<pointer>'` prints `1`.

**Why:** #13353 — ship's merge-base lint found `work/SKILL.md` 601 bytes over after compound routed a bullet into it; the ship-time trim dropped the "hash-pin the prefix" step and left a pointer ("learning dated 2026-12-02") that matched 10 files, and a separate review round was needed to restore both. See `knowledge-base/project/learnings/2026-12-03-the-edits-i-made-to-pass-the-lints-changed-what-the-text-said.md`.
