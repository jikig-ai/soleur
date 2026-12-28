---
title: "Naming every count in a line does not tell equal counts apart"
date: 2026-12-28
category: test-failures
module: iron-proxy-build
issue: 14828
tags:
  - test-design
  - mutation-testing
  - review-process
---

# Learning: naming every count in a line does not tell equal counts apart

## Problem

`scripts/iron-proxy-build.sh` reads 15 counts with one `read -r total critical high ...` and prints them in one line. The rows of `scheduled-egress-injector-watch.test.sh` matched only the start of that line, so two swapped names stayed unseen. The fix wrote every count into the expected line, and the commit message said "swapped counts are red".

A seat then swapped each of the 105 pairs. Six swaps still left every row green: in each of the rows that name both counts, the two have the same value (for example `critical=2` and `fixable_critical=2`).

## Solution

- The row `medium` has other values than the row `gating`, so `medium`, `negligible` and `unknown` are told apart now, and `fixable_high` from `fixable_unknown`.
- The plan names the limit: no row tells six other pairs apart. A swap there prints a wrong count; it does not change the FAIL or DONE verdict.

## Key Insight

For fields that are read by position, the full expected line is only as strong as its values. Two fields are tested apart only if some row gives them different values and shows both. One fixture with pairwise different values does more than many rows with zeros and equal numbers. To check it, swap each pair and list the swaps that stay green.

## Session Errors

- **A test asserted that a folder does not exist, but the stub `git` never makes one.** It could not fail. Its neighbour, which looked for `GIT_*` names left at `git init`, matched a line that was always empty. **Prevention:** for each "nothing is left" assertion, first make the stub show the thing when the fix is taken out. The stub now prints every `GIT_*` name and value, and moving the unset line turns the row red.
- **The runbook told the reader to check for a deletion, but not what to read or with whose token.** The wording was right as a legal text and could not be followed as a step. **Prevention:** give each legal sentence in a runbook a command, and an action for each answer.
- **The first fix covered only runs that wait for a click.** A run that is already building also passes on the old go. **Prevention:** list the states of the thing (waiting, building, ended) before writing which ones to cancel.
- **The verifier ran in the same batch as the last targeted seats.** Its one wording finding then came after the verification pass, and that means a full panel for a text fix. **Prevention:** follow item 5 of `risk-tier-and-fix-rounds.md` as written: the verifier starts after the last round has returned and its fixes are in.
- **A commit message claimed more than the rows prove.** **Prevention:** write "tells X, Y and Z apart", from the list of mutations that were run, and not "swapped counts are red".
- **Two checks and one suite hit a time limit that I had set.** The lint gate, the markdown sweep and the mutations suite gave no verdict on a busy machine. **Prevention:** a limit that is reached is "not measured"; run it again alone with more time, or leave it to CI and say so.
- **A reboot lost the first planning attempt.** The second one wrote its skeleton first and finished. **Prevention:** the skeleton-first rule of the plan skill already covers it.

## Where this belongs

It fits as one bullet in the brief of `test-design-reviewer` ("for fields read by position, ask for one fixture with pairwise different values"). It is not added here, because #14828 is limited to its seven files.

## Tags

category: test-failures
module: iron-proxy-build
