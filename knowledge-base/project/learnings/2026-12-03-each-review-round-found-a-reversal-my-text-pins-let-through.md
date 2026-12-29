---
title: Each review round found a reversal my text pins let through
date: 2026-12-03
category: test-failures
module: plugins/soleur (prose-pin tests)
tags: [test-design, cq-assert-anchor-not-bare-token, mutation-testing, prose-contract]
issues: [13353, 13441, 13202, 13222]
---

# Learning: a text pin has to match a whole sentence, exactly once, on comment-stripped text

## Problem

PR #13441 added prose rules to three skills, plus suites that pin the prose. Three review rounds each found ways to reverse a rule while the suite stayed green:

1. **Panel.** Needles were bare words (`stays owed`, `exactly one learning file`). Mutations such as "applies when any one of these holds" and "ship fits it later" survived.
2. **Fix round 1.** Needles became clauses starting at the verb. A negation in front ("you need not confirm", "never fit the bullet HERE") still contained the needle. So did a sentence placed before the pinned one, or a comment opened above the anchor and closed inside the slice.
3. **Test-design seat.** A needle was supplied by another sentence: the **Why:** line, or a `#` comment trailing a `printf` the fixture never runs.

## Solution

One helper shape, now used in `route-budget-fit.test.sh` and the F4n block of `affected-tests.test.sh`:

- Strip HTML comments from the **whole file** before slicing, including an unterminated `<!--`: `perl -0pe 's/<!--.*?(?:-->|\z)//gs'`.
- Slice by anchors that each occur exactly once, so a renamed anchor reds. End the slice at the next heading of any level.
- Split the region into sentence fragments: `tr '\n' ' ' | tr -s ' ' | perl -pe 's/([.;:]) +/$1\n/g'`.
- Require each rule fragment as a whole line, exactly once: `grep -cxF -- "$fragment"` equals `1`. A word added before or after a clause changes the fragment.
- For a source check on a `printf`, require the text inside the format string. Anchor it between the fixed text before it and the format's closing `\n'`, never anywhere on the line.
- Write the residuals in the test header. Here: an **added** contradicting sentence stays green, including one ending in `.`/`;`/`:` placed right before a pinned sentence; and a heading inside a code fence is not detected.

Each round's reported survivors were re-run against the new pins in a sandbox: 25, then 28, all RED, with the instrument control green before and after.

## Key Insight

A presence pin protects the words, not the meaning. Its unit has to be the sentence, bounded on both sides, and its blind spots have to be written down. Otherwise each review round finds the next sibling shape. The fix-round reference already says to state residuals after two rounds of sibling findings. This PR needed three to reach that point, because the second round fixed shapes instead of the unit.

## Session Errors

1. **The local affected gate ran in full mode.** The diff edits `scripts/lib/test-affected-paths.sh`, so it fell back with `runner-changed`, ran every suite, and loaded a contended host. It was stopped at the operator's direction, and CI became the receipt. Recovery: killed the session group by sid. **Prevention:** a diff that edits the runner's edge map always selects the full battery; on a contended host go straight to the CI receipt.
2. **The review scan gate refused.** `plugins/soleur/scripts/affected-tests.test.sh` times out under shellcheck, on main too. Recovery: recorded on #13222 and disclosed as not SAST-clean. **Prevention:** tracked by #13222.
3. **A `ps | awk` pattern matched itself and a hook blocked it.** Recovery: anchored on an argv slot. **Prevention:** already hook-enforced.
4. **CI rename-guard failed.** The plan staged the learning under `specs/` and later moved it with `git mv` into the allowlisted `learnings/`. Recovery: rewrote the branch so the file is a plain add; the tree was byte-identical. **Prevention:** a `plan-sharp-edges.md` bullet saying to stage drafts outside the repo, or add them at their final path.
5. **The sandbox control was red.** `test-helpers.sh` sources `test/lib/git-fixture-env.sh`, which was not copied. Recovery: copied `test/lib`; the control row is why the battery was not misread. **Prevention:** always run the control first and refuse a battery whose control is red.
6. **`awk -v` processed backslash escapes, so the slice came back empty.** Recovery: passed the regexes via `ENVIRON`. **Prevention:** a comment in the suite says why.
7. **Hooks blocked an `rm -rf` on a sandbox path and a Write into `.git/worktrees/`.** Recovery: `soleur-sandbox.sh rm`; brief written to the scratchpad. **Prevention:** already hook-enforced.
8. **The pins were bare words, then verb-start clauses.** Three rounds each found survivors. Recovery: the whole-sentence, exactly-once, comment-stripped helper. **Prevention:** a bullet in the test-design-reviewer agent asking for a negation-prefix and an appended-clause mutation on every text pin.
9. **The pointer check's `git ls-files` could never pass for an untracked learning.** The agent-native seat found it. Recovery: `git ls-files -co --exclude-standard`. **Prevention:** QA's "skill-prose change gets a constrained DRY RUN" note. Run each new command once when writing it, not at QA.
10. **completion-floor reported `missing=attestation-trailers` after the fix-round commit.** It reads only the last commit, and a fix round never carries `Reviewed-Coverage:`. Recovery: disclosed and continued. **Prevention:** tracked by #13202 (comment added).
11. **The collision pre-check flagged this branch's own draft PR (forwarded).** Recovery: recognised as not a collision. **Prevention:** none needed.
12. **Planning was scaled down for a 3-file change (forwarded).** Recovery: none needed. **Prevention:** none needed.

## Related

- `knowledge-base/project/learnings/2026-12-03-the-edits-i-made-to-pass-the-lints-changed-what-the-text-said.md`
- `knowledge-base/project/learnings/2026-11-11-each-fix-round-found-the-next-sibling-until-the-test-stated-its-residuals.md`
- `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` (state the residuals after sibling findings)
