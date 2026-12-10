---
title: A conflicted count pin is recomputed on the merged tree, not summed from the two sides
date: 2026-12-10
category: workflow-patterns
module: .claude/hooks/grep-q-pipe-guard.test.sh
tags: [merge-conflict, count-pin, ratchet, test-design, runbook-extraction]
issues: [9294, 13756, 13788, 13839, 13876]
---

# Learning: a conflicted count pin is recomputed on the merged tree, not summed

## Problem

`PJ_TRIPLES` in `.claude/hooks/grep-q-pipe-guard.test.sh` pins the number of (test, verb, producer)
triples the pipe-join derivation finds. When #13756 (native `/rotate`) merged `origin/main` after
#13788 had landed, both sides had moved the pin from the same base and the line conflicted. Adding
the two sides' deltas gave 442. The guard needed 443.

The extra triple existed on neither side alone. #13788 made `scripts/lib/doppler-read.sh` pipe into
`jq`, and #13756's rotate suite already carried a `jq` pass-through pair; only the merged tree had
both, so only the merged tree had the triple joining them.

## Solution

Resolve the conflict by running the recompute on the merged tree and taking its number:

```bash
PJ_ALL="$(git ls-files)"; . <(sed -n '/^# PJ-DERIVE-BEGIN/,/^# PJ-DERIVE-END/p' .claude/hooks/grep-q-pipe-guard.test.sh); pj_join_pairs | LC_ALL=C sort -u | wc -l
```

The recompute comment in the guard now says so at the place the conflict marker appears (PR #13876).

## Key Insight

A count derived from a JOIN over the tree is not additive across branches. Any pin whose value comes
from pairing two populations (producers with stubbing suites, mention lines with accept anchors,
callers with callees) can grow in the merge by a pair neither side contains. Summing deltas is only
valid for a count of independent items. For a join, derive, never add. This is the conflict-time
form of `2026-10-26-a-ratchet-green-on-the-branch-tip-was-red-on-the-merged-tree.md` and
`workflow-patterns/2026-11-07-a-cleanup-pr-owes-its-counts-to-the-merged-tree-and-its-premises-to-a-fresh-read.md`.

## Secondary lesson: an extracted block ends at the next sibling of any shape

PR #13876's R3b row extracts the runbook's step-3 log filter and runs it over a sample log. The
first scoping fix ended step 3's block at a line starting `4. **`. A fix-round review showed that
un-bolding step 4's heading made the block run on into step 5 (and on to a later `4. **` in another
list), so a filter moved to step 5 still passed. Ending the block at any column-0 numbered line
(`/^[0-9]+\. /`) closes it; the start anchor stays specific so a reworded step 3 fails closed. Rule:
start a scoped extraction on the one heading you mean, and end it on the next sibling of any shape,
never on one particular heading.

## Session Errors

1. **Proposal tail offset was wrong when copying approved proposal 13751-07.** Recovery: re-read the
   proposal and copied by the body marker. **Prevention:** one-off; copy approved text by marker,
   not by line offset.
2. **An AC-tick `sed` missed its target on the first try.** Recovery: re-ran with the exact line
   prefix and grepped the result. **Prevention:** one-off; already covered by "grep after edit".
3. **`gh issue create` was refused by a hook until `--label meta/machinery` was added.** Recovery:
   added the label. **Prevention:** hook-enforced already; its message names the fix.
4. **`test-all.sh --print-selection` was killed for low memory on the contended host.** Recovery:
   operator set ci-is-the-gate; targeted suites only. **Prevention:** environmental; the operator
   ruling covers it for this session.
5. **The stop hook flagged a turn ending on an unkept "I'll synthesize" promise.** Recovery: ended
   waiting turns with a "Paused: …" line. **Prevention:** hook-enforced already.
6. **The review-evidence format check was refused by `ship-unpushed-commits-gate.sh` while the
   trailer commit was unpushed,** although the block only reads a comment (`gh api`, `gh pr view`).
   Recovery: scanned and pushed the trailer commit, then re-ran the check (`EVIDENCE_FORMAT ok`).
   **Prevention:** recurring for every review that follows the documented order; recorded on #13456
   (moving that gate onto `lib/gh-merge-anchor.sh` is the fix for non-merge matches).
7. **The first R3b scoping fix ended the block at one specific heading.** Recovery: fix-round
   test-design seat found it; block now ends at any numbered line; a sandbox control (177/0) and three mutation arms re-run,
   all three red R3b (recorded in commit 4b37b9fb64).
   **Prevention:** the secondary lesson above, routed to the work skill's test-harness sharp edges.
8. **Glossary entries paraphrased their definers and one cited a term with no definer;** the
   approved learning carried two wrong timings. Recovery: pointers rewritten; timings corrected in an
   appended note (approved text kept). **Prevention:** covered by `soleur:kb-glossary`'s
   point-never-paraphrase rule and the append-only rule for dated records.

## Tags

category: workflow-patterns
module: .claude/hooks/grep-q-pipe-guard.test.sh
