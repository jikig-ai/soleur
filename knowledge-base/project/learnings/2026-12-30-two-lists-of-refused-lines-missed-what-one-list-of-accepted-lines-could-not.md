---
title: Two lists of refused lines missed what one list of accepted lines could not
date: 2026-12-30
category: security-issues
module: scripts/pr-stateless-plan.sh
issue: 14331
pr: 14986
tags: [terraform, awk, mawk, guard, review, hand-written-lexer]
---

# Learning: two lists of refused lines missed what one list of accepted lines could not

## Problem

`scripts/pr-stateless-plan.sh` removes `import` blocks from Terraform code with an `awk` line reader, because no HCL parser is at hand. A block that ends later than it seems takes
real resources with it, and the comparison is green without them.

The review found a way past it in three rounds:

1. a `*/` or a heredoc end inside the block;
2. the header of another block, with a quoted, then an unquoted label;
3. a label outside ASCII (`gïvre {`), which the pattern for headers did not match.

Each fix named the shape that the last round had shown. The third one also had a cost: the pattern for headers had a repeated group inside a repeated group, and under `mawk` a
40-character name never finished.

## Solution

One list of accepted lines: `name = value`, a line that starts with a quote, a closing bracket, a comment, an empty line. Everything else is refused, with the way out in the message.
Both patterns for headers went away. One refuse rule stays in front of the list: no line of the block may hold `/*`, `*/` or `<<`, because the value of an accepted line can still
open a comment or a heredoc. A header has no `=` after its first word, so no label can pass, in any alphabet. The new version and four earlier ones ran over 600 generated blocks:
nothing that an earlier version refused is accepted now.

Three more facts from the same rounds:

- `fflush()` without a file name gives no usable status in `mawk`; `fflush("/dev/stdout")` does. A cut write was reported under `gawk` and not under `mawk`, which is the default `awk` of the Ubuntu 24.04 container image.
- `git archive` leaves out files that are marked `export-ignore`. Code that must be read whole comes from `git read-tree` into an index of its own and `git checkout-index`.
- A link above the root looks the same as a missing root. Read the links from the commit (`git ls-tree`, modes 120000 and 160000), at, above and below each path, before anything asks
  whether the root exists.

## Key Insight

When a line reader stands in for a parser and a wrong guess is silent, list what is accepted. A list of refused shapes is complete only for the shapes that someone has already
found. The second finding of the same kind is the moment to turn the list round, not the third.

## Session Errors

1. **A suite was called refused because of the suites beside it.** A privacy hook refused commands that named `r2-p4-fence.test.sh`, `r2-state-move.test.sh` and
   `fixture-relative-assert.test.sh` together. A loop then ran the first one all the same, as a member of a list; that result was set aside and told to the user. The third one is
   not refused when it is started alone. A ratchet lane run that was cut off had already printed it as red, and that line was set aside as well, so a real defect (four writes in `scripts/pr-stateless-plan.sh` without
   `assert_fixture_dir`) came out only after the verification pass. Recovery: the suite ran alone, the defect was fixed, and the review got one more round; CI decides the two `r2`
   suites. **Prevention:** try each suite alone before you call it refused, and print the members of a runner before the first start (routed to the review reference).
2. **The fix for the inert values broke a closed set.** The new footer named the file by its path, which only a fixed set of files may do. The suite that says so was in the list of
   suites to run, but the commit went out before its verdict. Recovery: the sentence says it without the path. **Prevention:** wait for every suite that names an edited file before
   the commit, or say that they are still running.
3. **A new pipe into `git` tripped the census of `grep-q-pipe-guard.test.sh`.** Recovery: a file instead of a pipe. **Prevention:** CI has this check; run it when a
   script gets a new pipe into a command that suites replace with a stub.
4. **A mutant stopped biting after the rule changed.** The accepted-line rule refused its fixture first, so the mutant proved nothing. The full run showed it. **Prevention:** none
   needed beyond the row that grades every mutant.
5. **A status message said that both relay suites had passed when one was still queued.** Recovery: corrected in the next message. **Prevention:** read the verdict file, not the plan.
6. **Commands that set an environment variable and committed, or did work before a push, were refused by hooks.** Recovery: stage, commit, scan and push as separate calls.
   **Prevention:** already enforced by the hooks.
7. **The bullet that this learning routed to the review reference broke a guard itself.** It quoted a command that starts with `bash scripts/`, a path that depends on the current
   directory, and `apps/web-platform/test/plugin-root-anchoring.test.ts` (row R2) refuses each new one. Recovery: the text names the option and the script. **Prevention:** run the
   repository-wide guards of `ready-run-wait.md` after the learning commit and before the last review seat, not at the end.

## Related

- `knowledge-base/project/learnings/2026-12-28-the-guard-banned-names-and-the-green-drift-run-was-not-clean.md`
- `knowledge-base/project/learnings/2026-10-12-a-guard-parsed-under-one-awk-and-a-review-fix-inherited-an-ignored-signal-and-only-a-second-interpreter-and-a-fresh-seat-saw-it.md`
