---
title: "A narrowed type check reported one config error and had checked nothing"
date: 2027-01-01
category: test-failures
module: apps/web-platform
issue: 14893
pr: 15098
tags: [typescript, tsc, control, census, performance, inventory]
---

# Learning: plant an error before you trust a check you built yourself

## Problem

The full `tsc --noEmit` was killed three times at about 3 GB, so I wrote a small config: the changed files and what they import. It printed
one error, a missing type package, and nothing about my files. That looked like "my files are fine". It was not: `tsc` stops after a config
or global error and never runs the semantic checks. With the config repaired, the same run found two real type errors.

## Solution

- Add a file with a planted type error as a run of its own, and trust the check only when that run reports it.
- In a config outside the app folder, `typeRoots` makes every folder there an implicit type package. List `types` explicitly, and only those
  with an `index.d.ts`.
- CI still runs the full check; the small one only shortens the wait.

## Key Insight

A tool that stops early prints less, and less output reads as success. This holds for every check built for one occasion: a filter, a subset,
a wrapper. The control (one input that must fail) costs one minute and is the only thing that tells "clean" from "not run".

Two smaller ones from the same work:

- **A scan of the whole tree does not need to parse the whole tree.** `runner-census.test.ts` parsed every file under `server/` in three tests
  to remove comments, then looked for one name. Removing comments can only remove a match, so the raw text is a safe first filter: 53 s
  became 7 s with the same result. Under load the old form ran into its time limit.
- **A second definition under an existing name breaks what is keyed by the name.** The tool inventory of ADR-355 kept one definition per short
  name. The fix lets a family name the file of its definition; a second one that no family names is still an error, and a test shows it.

## Session Errors

1. **The small type check was read as a pass before it had checked anything.** **Recovery:** repaired the config and planted an error.
   **Prevention:** the bullet in `work-test-harness-sharp-edges.md`.
2. **The first fix commit did not contain a new file that the code imports.** `git diff --name-only | xargs git add` lists tracked files only.
   **Recovery:** a second commit. **Prevention:** read `git status --short` for `??` lines before the commit, not after it.
3. **A commit during a mutation run left four rows without a verdict.** **Recovery:** the rows were left to CI. **Prevention:** already written
   down after PR #14940; it happened again because the commit was one small line.
4. **The control step of the next mutation run ran into a time limit** at a load of about 50. **Recovery:** CI runs the rows.
   **Prevention:** look at the load before you start it, and give the work to CI when other sessions use the machine.
5. **The full `tsc` was killed at about 3 GB.** The cause was not found: no memory limit on the process group, no kernel message.
   **Recovery:** the small check here, the full one in CI. **Prevention:** none proposed.
6. **The first full test run died when `/tmp` was full.** **Recovery:** `TMPDIR` on `/var/tmp`. **Prevention:** none new.
7. **Hooks refused five commands** (two searches of the process list, two reads near `.env` files, marking the pull request ready before the
   push). **Recovery:** reworded or reordered. **Prevention:** already enforced.
8. **A CI job failed on a timeout of the shared dev database** in a test's clean-up. **Recovery:** the next push runs it again.
   **Prevention:** none proposed.

## Related

- `knowledge-base/project/learnings/test-failures/2026-12-29-every-review-round-found-the-next-hop-because-all-fixtures-shared-one-name.md`
- `knowledge-base/project/learnings/2026-09-07-every-instrument-i-built-to-check-my-own-work-could-not-tell-clean-from-never-ran.md`
