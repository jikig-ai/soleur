---
title: bash -n on a reconstructed prefix is a top-level shell reachability oracle
date: 2026-12-11
category: ci-cd
tags: [workflow-patterns, extraction-tests, shell-static-analysis, review-fix-rounds]
---

# Learning: bash -n prefix oracle replaces hand-rolled shell control-flow scanners

## Problem

The canonical-parity suite extracts the bot composite action's YAML-embedded shell parser and executes it, to prove the checked-in parser text is the production parser. The first reachability proof was a hand-rolled shell scanner — a partial tokenizer tracking `if`/`while`/`for`/`case` nesting. Review then found the holes a keyword list cannot close: an uncalled shell function wrapping the parser passed extraction (the scanner did not model function definitions), and a `CHECK_NAMES+=(...)` append inserted between the parser extraction boundary and the posting loop lived in neither extracted region.

## Solution

Two mechanisms, both cheaper and stronger than the scanner they replaced:

1. **The `bash -n` complete-prefix oracle.** At a genuinely top-level statement boundary every preceding shell construct is closed, so the reconstructed shell prefix up to (but not including) a top-level anchor is syntactically complete — and `bash -n` accepts it. Any unclosed wrapper (dead function, `if false`, brace group, subshell) makes the prefix unbalanced and `bash -n` rejects it. This covers deferral shapes no hand-written keyword list can enumerate, because bash's own parser is the oracle. Verified on the real action.yml: both anchor prefixes parse clean; all four mutation shapes (if-false, dead function, brace group, seam append) are rejected.
2. **A single-write invariant for the extraction seam.** If two regions are extracted separately, the gap between them is uncertified surface. Rather than widening extraction to cover the gap, forbid the dangerous operation outside the certified span entirely: no stripped shell line outside the parser span may write `CHECK_NAMES` (reads are always quoted expansions that never begin a stripped line). Seam insertions then fail extraction regardless of which region they fall in.

## Key Insight

When a test needs to prove shell text is reachable at top level, do not write a shell parser — use the shell's parser. `bash -n` on the prefix is a completeness oracle: syntactically complete prefix iff the boundary is top level. The same trick fails closed on heredocs, quoting, and every future shell construct, because it is not a model of the grammar.

Adjacent lessons from the same fix round:

- **A `grep -q` as the last stage of a pipeline is a pipefail race** (SC2337 is a real finding, not noise): grep exits on first match, SIGPIPEs the upstream producer into nonzero, and the whole pipeline reads as no-match. Feed grep through process substitution (`grep -q pat < <(producer)`) so only grep's status counts.
- **Line-oriented YAML scanners miss folded scalars.** Plain, quoted, and `>`-block run scalars all continue onto more-indented lines, and a shell backslash continuation joins lines even inside literal `|` blocks. A conservative join accumulator (test both the physical line and the space-joined accumulation) closes the evasion; the over-join direction is safe for a lint because over-classification means more scrutiny.
- **Test failure paths are emit boundaries too.** An assertion helper that prints the raw haystack on mismatch re-emits the exact hostile bytes the suite is trying to keep out of CI logs — precisely when the sanitizer under test has regressed. Compare byte-exact, render sanitized.
- **Anti-vacuity floors must move in the same commit as the rows they protect.** A merge resolution that adds four straight-line test rows but keeps the block floor and global MIN_CASES unchanged leaves the new rows unprotected: deleting them later satisfies the stale floor. (Companion to 2026-12-10-a-conflicted-count-pin-is-recomputed-on-the-merged-tree-not-summed.)
- **`|| true` on a command whose exit status is part of the contract certifies partial output.** Capture `rc` explicitly (`out=$(cmd) || rc=$?`) and assert rc alongside output shape.

## Tags

category: workflow-patterns
module: required-checks-canonical-parity
symptoms: extraction-proof-gaps, scanner-evasion, floor-staleness
