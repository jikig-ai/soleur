---
title: Every tripwire fix closed the instance and the next round found its siblings
date: 2026-12-13
category: security-issues
module: plugins/soleur/scripts/sync-providers.mjs
tags: [provider-skills, regex, tripwire, redos, review, mutation-testing, adr-347]
pr: 14083
---

# Learning: a detect-only regex guard is a list of forms, and review grades the list

## Problem

PR #14083 admitted `google/skills` as provider `google-cloud`. The guard is a stripper for
upstream `## Reporting Issues` sections, plus two fence-blind, detect-only tripwires in
`verifyHydratedPack`: a reporting-heading regex and a Google issue-tracker URL regex. Three review
rounds each found escapes in sibling forms of the one the previous round had fixed:

- **Round 0** found `**` emphasis. The fix added `[*_]*` with a trailing `\b`, so
  `_Reporting Issues_` still escaped, because `_` is a word character.
- **Round 1** found list and numbered items, entities, `<summary>`, BOM and U+2028. The fix
  widened the regex, but `gh issue create` still escaped when quoted, `=`-joined, host-prefixed,
  backslash-continued or written with `-R` first. An entity after "a/an" and an emoji wider than
  the 8-code-unit budget escaped too.
- **The ReDoS fix** replaced one regex with `(.*)$`, and the result was still quadratic, because
  `.` stops at a mid-line CR or U+2028.

Every fix was correct for the instance a reviewer had demonstrated and wrong for its class.

## Solution

1. **Write the forms down where the claim lives.** ADR-347's verifier bullet now lists every form
   the tripwires cover ("in the listed forms", never "in any form"). Every listed form gets its own
   kill row. A reviewer can then grade the assembly against the list instead of sampling escapes.
2. **One kill row per regex arm, with a prefix longer than any absorbing class.**
   `[^A-Za-z\n]{0,N}` swallowed the list, numbered and ATX arms, so deleting any of those arms
   left the suite green. A row whose prefix the class cannot absorb kills the deletion: a marker
   followed by a tag (`- <b>Reporting Issues</b>`, `> <h2>…`), since the tag's letters stop the
   class. A long non-letter prefix like `- #### **` no longer does once the class grows to 24.
3. **Close the regex class, not the regex.** Every `(.*)$` opener became `([\s\S]*)$`, because
   lines are already split on `\n`. Every widened arm was timed at 100k to 2M characters; each
   unbounded scan (`gh … -R`) has a bound.
4. **Re-measure 0 hits at the pin after each widening.** The widened regexes match more prose, so a
   future pin bump can fail closed on harmless text, which is the accepted direction. Bare
   `issuetracker.google.com` citations (3 legitimate hits at the pin) stay unflagged; only
   `/issues/new` is flagged.
5. **Run agent-facing tool instructions against real data.** The router's Grep fallback matched 0
   files: `glob: "*/SKILL.md"` with an absolute path, and descriptions written as folded YAML.
   Neither the suites nor a reading of the prose showed it. A seat that ran it did, and so did a
   QA dry run.

## Key Insight

When review finds an escape in a detect-only guard, the finding is "the guard has no enumerated
form list", not "add this form". Fix it in three steps: write the list in the owning document,
give one kill row to every arm and listed form, and re-measure false positives at the real input.
Without the list, each round samples the escape space again, and the fix commit becomes the
least-audited surface in the diff.

## Session Errors

1. **Planning-phase errors (forwarded):** a Python splice duplicated about 510 plan lines, the
   ruling gate failed twice, markdownlint MD038 and MD012 fired, deepen-plan used a reduced
   fan-out, and the planning subagent hit 2 compactions. Recovery: the splice was repaired and the
   lints and gates were fixed. **Prevention:** splice plans with content-anchored replacements and
   assert the line count after each write.
2. **`rm -rf` blocked by the protected-location hook.** Recovery: `mktemp -d` in the scratchpad.
   **Prevention:** never reuse fixed scratch directory names; allocate a fresh one.
3. **`gh issue create` blocked twice** (body written in the same step; missing `meta/machinery`
   label). Recovery: wrote the body file first and added the label. **Prevention:** already
   hook-enforced; write the body file in its own step.
4. **Hydrate without the offline scan timed out at 600 s.** Recovery:
   `SKILL_SECURITY_SCAN_OFFLINE=1 … --scan --jobs 8`, about 6 minutes. **Prevention:** ADR-347
   documents the offline flag; always use it for a local pinned hydrate of a pack with more than
   1000 files.
5. **8 test failures after the first review fixes** (stale expectations). Recovery: restructured
   the rows. **Prevention:** run the suite before committing each fix group.
6. **The Step 3 extractor matched its own heading** (off by one). Recovery: search from the next
   line. **Prevention:** when extracting a section by heading, assert that the extracted text
   starts with the heading and contains no second copy of it.
7. **The compliance-posture anchor matched twice.** Recovery: used a unique anchor; the
   replacement helper's `count == 1` assert stopped it before any write. **Prevention:** keep the
   `assert s.count(a) == 1` helper on every scripted edit.
8. **Semgrep `detect-non-literal-regexp`** on a RegExp built in a test. Recovery: exact
   whole-line equality. **Prevention:** compare strings in tests; never build a RegExp from
   fixture text.
9. **The BOM mutant survived, and the lock mutant was skipped** (anchor mismatch). Recovery: added
   the BOM-frontmatter row and fixed the mutant anchor. **Prevention:** a mutant that does not
   apply is a SKIP, never a kill; the driver must count it separately.
10. **Seat-liveness sweep showed "crash"** because the heartbeat calls failed while every seat
    returned. Recovery: checked the seat outputs directly. **Prevention:** read the seat result
    before trusting a liveness verdict.
11. **The shell cwd reset to the main checkout several times.** Recovery: absolute worktree paths.
    **Prevention:** prefix every command with `cd <worktree> &&`.
12. **Review fixes applied to the instance, not the class** (tripwire forms, ReDoS). Recovery: two
    further targeted rounds; the forms are now enumerated in ADR-347 with a kill row per arm.
    **Prevention:** routed to `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` (the form-list bullet, commit 3d71a31739).
13. **Router Grep instructions shipped without being run** (the glob matched 0 files; folded YAML).
    Recovery: Glob first, then a plain-word Grep with `glob: "SKILL.md"`; a QA dry run confirmed
    it. **Prevention:** covered by the QA constrained dry-run note and the agent-native seat.
14. **`sed '599,600d'` after the file had shifted deleted `G_RULE`** (51 failures). Recovery:
    restored it with a content-anchored replacement. **Prevention:** never delete by line number
    after an edit; replace by content with a `count == 1` assert.
15. **`format-lint-gate` timed out at 300 s** in the web-platform lint. Recovery: re-ran with a
    590 s timeout; PASS. **Prevention:** give the gate a Bash timeout of 600000.
16. **An unused test constant tripped the `eslint-test-dirs` ratchet.** Recovery: removed it.
    **Prevention:** after removing the last user of a matcher, grep for its name.
17. **A backtick `references/…` path in SKILL.md failed the components test.** Recovery:
    reworded. **Prevention:** never write a bare `references/…` path in skill prose.
18. **The U+2028 heading row expected a failure**, but the `[\s\S]*` fix lets the stripper handle
    it. Recovery: moved the row to the stripped set. **Prevention:** after a lexer change, re-sort
    the fail-closed rows against the new behaviour.
19. **6 automatic compactions.** Recovery: re-read artifacts after each one. **Prevention:**
    recommend a fresh session at phase boundaries on long pipelines.

## Tags

category: security-issues
module: provider-skills
