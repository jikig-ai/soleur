# Fit a routed bullet to its file's byte budget

Read from compound's Route Learning to Definition step 3, or from compound-capture Step 8.4, when either check there fails: the routed file no longer fits its byte budget, or the bullet's pointer does not match exactly one learning file.

After the append, the routed file must still pass the body-budget lint: `git fetch --no-tags --quiet origin main && python3 "$(git rev-parse --show-toplevel)/scripts/lint-skill-body-budget.py" --base "$(git merge-base origin/main HEAD)"`. Ceilings live in `plugins/soleur/test/skill-body-budget.json` and are read from the merge base, so the same diff cannot raise them. For a budgeted SKILL.md, a lint pass is not enough. Leave at least 50 bytes under its ceiling, the margin ship's ready run requires ([ready-run-wait.md](../../ship/references/ready-run-wait.md)): `jq -r '.ceilings.<skill>' <(git show "$(git merge-base origin/main HEAD)":plugins/soleur/test/skill-body-budget.json)` minus `wc -c < plugins/soleur/skills/<skill>/SKILL.md` must be at least 50. If the file does not fit, fit the bullet here, before the commit, by one of two routes:

1. Move the detail into a step-gated `references/` file of the target skill, and link it from the bullet.
2. Shorten the bullet. List each rule clause of the learning's Solution that the bullet carried. Keep every clause, or name the dropped one in the commit body.

Either way, the pointer must still match exactly one learning file. Count tracked and untracked files, because the learning being routed may not be committed yet: `git ls-files -co --exclude-standard -- 'knowledge-base/project/learnings/**' | grep -cF '<pointer>'` prints `1`.

**Why:** #13353 — a ship-time trim dropped a rule clause and left a pointer that matched 10 learning files. See `knowledge-base/project/learnings/2026-12-03-the-edits-i-made-to-pass-the-lints-changed-what-the-text-said.md`.
