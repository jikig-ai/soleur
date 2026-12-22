---
title: Dropping one entry per mutant proves "followed", never "one shared source"
date: 2026-12-20
category: test-failures
module: scripts/lib/infra-triggers.sh
issue: 14381
pr: 14447
tags: [guard, parity, single-source, mutation, structural-enumeration]
---

# Learning: dropping one entry per mutant proves "followed", never "one shared source"

## Problem

#14381 replaced five hand copies of the infra trigger list with one sourced lib
(`scripts/lib/infra-triggers.sh`). The parity guards checked that each consumer
names the lib, and each mutant dropped ONE entry from the lib and checked that
every consumer followed. The author's battery was green.

The structural-enumeration review seat then found four P1s that eight
adversarial seats had missed. A consumer could still pass every guard while it
kept a hand copy of any OTHER entry, read `git diff` directly, or ran its own
check after the receipt. "Every consumer follows a dropped entry" is a weaker
property than "no consumer holds any entry of its own".

## Solution

Assert the NEGATIVE over the whole consumer file, for every entry:

- Guard 4 (`literal_hits`): no consumer's code may hold any entry as a
  whole-token literal. It normalises regex spellings (`[.]`, `\.`, `[/]`,
  `\/`, `[-]`), matches directory entries with or without the trailing slash,
  and skips only pure `echo "..."` lines. The lib itself is exempt. Each copy
  shape has one mutant: R1–R6 (one per entry), RX regex, RE echo-pipe, RG slashless
  case glob, W1, O1, plus a prose line that must still pass.
- A census: no non-test shell file outside the manifest may name the lib in
  code. It has a population floor (≥200), and its mutant uses a `$TMP_ROOT`
  fixture root.
- The P4 premise sources the lib and walks `AFFECTED_CONSUMED_EDGES` first match
  first, as the classifier does. It does not re-count a text grep.

The fix round (3 seats on the fix range) found three ways the NEW negative
could be satisfied while the defect was live: an echo skip that covered piped
echoes, directory entries missed when written without the slash, and a premise
mutant that only re-counted text. All three are now fixed and have mutants.

## Key Insight

For a single-source refactor, the property is "no consumer holds an entry of
its own", and it has two populations: the entries (every one, not one sample)
and the consumers (every file, not only the ones the manifest names). A mutant
that drops one entry samples one point of one population. Enumerate both axes,
and assert absence over each. A new negative guard is itself a guard: list the
spellings it normalises away before trusting it.

## Session Errors

1. **Planning-phase hiccups** (forwarded): `gh pr view --json merged` needed a retry with `mergedAt`. Two issue-filing hook refusals happened, and #14449 was filed. D7 wording was corrected by the CTO. Markdownlint fixes were applied. — Recovery: resolved during planning. — **Prevention:** none new; existing hooks caught them.
2. **The mutant battery dropped one entry only** — Recovery: Guard 4, the census, and the P4 premise rewrite. — **Prevention:** plan-sharp-edges.md bullet (routed in this PR): for a single-source refactor, prescribe a negative over all entries in every consumer, plus a census of non-manifest consumers.
3. **The new negative had three bypasses** (echo skip too broad, slashless directories, P4 text re-count) — Recovery: fixed in ea9bda8, with mutants. — **Prevention:** the same bullet. Enumerate what the guard normalises away, and give each normalised spelling its own mutant.
4. **The measurement `sed` failed with "unterminated s"** because `[.` opened a collating element — Recovery: reordered the bracket as `[].^$*+?(){}|\\[]`. — **Prevention:** put `]` first in a bracket expression that escapes regex metacharacters.
5. **The census mutant first wrote into the repo tree** — Recovery: a `$TMP_ROOT` fixture with a root parameter. — **Prevention:** existing work check 6.6 (fixture ratchets before the first commit).
6. **The P4 mutant's `sed` delimiter `|` clashed with the pattern** — Recovery: switched to `#`. — **Prevention:** pick a `sed` delimiter that is absent from the pattern.
7. **The suite floors were stale** (wait 242 → 243, owed 524 → 528) — Recovery: raised in the same commits. — **Prevention:** existing work-skill rule: raise the floor in the same edit that adds the row.
8. **The fixture-relative-assert ratchet went red on 4 `cp` rows** — Recovery: regenerated the baseline. The rows mirror sibling rows that are already baselined. — **Prevention:** existing work check 6.6.
9. **A direct sweep read a tree that was still being edited** — Recovery: stopped it, and did not trust its result. — **Prevention:** never start a suite sweep while edits are pending; commit first.
10. **A hook blocked `pgrep -f`** — Recovery: `proc.sh list_runs`. — **Prevention:** already hook-enforced.
11. **The local gate returned rc=4 `runner-refused`** (a sibling full gate was running) — Recovery: disclosed as "not a pass"; CI's full battery runs when the PR is marked ready. — **Prevention:** existing gate contract.
12. **Commit edfb42374b is missing its Co-Authored-By line** — Recovery: none needed. — **Prevention:** one-off.

## Tags

category: test-failures
module: scripts/lib/infra-triggers.sh
